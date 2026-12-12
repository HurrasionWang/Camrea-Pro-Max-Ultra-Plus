@preconcurrency import AVFoundation
import Foundation

enum CameraEvent: @unchecked Sendable {
    case running(Bool)
    case device(AVCaptureDevice, CameraCapabilities)
    case metering(CameraMetering)
    case photo(Result<CapturedPhoto, Error>)
    case nightStarted(Date, Int)
    case stackCancelled
    case recordingStarted(Date)
    case movie(Result<URL, Error>)
    case interrupted(String?)
    case configurationFailed(String)
    case controlFailed(String)
}

/// Every capture-session mutation and device lock lives on this serial queue.
/// The preview layer alone reads `session` on the main thread, as required by UIKit.
final class CameraEngine: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "camera.luma.session", qos: .userInitiated)
    private let event: @Sendable (CameraEvent) -> Void
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var photoProcessors: [Int64: PhotoProcessor] = [:]
    private var observations: [NSObjectProtocol] = []
    private var meterTimer: DispatchSourceTimer?
    private var configured = false
    private var wantsActive = false
    private var recordingBusy = false
    private var stopRequested = false
    private var captureAngle: CGFloat = 90
    private var mode: CaptureMode = .photo
    private var spec = VideoSpec(height: 1080, fps: 30)
    private var codec = AVVideoCodecType.hevc
    private var codecFormats: [AVVideoCodecType: AVCaptureDevice.Format] = [:]
    private var encoding = PhotoEncoding.jpeg
    private var selectedSize: PhotoSize?
    private var stack: ExposureStack?
    private var adjustedExposureLimit = false
    private let motion = MotionMonitor()
    private var nightMeter = NightMeter()
    private let processing = DispatchQueue(label: "camera.luma.night", qos: .userInitiated)
    private let zoomLock = NSLock()
    private var nextZoom: (value: Double, deviceID: String, ramp: Bool)?
    private var stabilize = true
    private var mirrorSelfies = false
    private var audioAllowed = false
    private var rearDeviceID: String?

    init(event: @escaping @Sendable (CameraEvent) -> Void) {
        self.event = event
        super.init()
        observeSession()
    }

    deinit {
        meterTimer?.cancel()
        observations.forEach(NotificationCenter.default.removeObserver)
    }

    func activate() {
        queue.async { [self] in
            wantsActive = true
            do {
                if !configured { try configure() }
                if !session.isRunning { session.startRunning() }
                if mode == .photo { motion.start() }
                event(.running(session.isRunning))
                publishCapabilities()
            } catch { event(.configurationFailed(error.localizedDescription)) }
        }
    }

    func suspend() {
        queue.async { [self] in
            wantsActive = false
            motion.stop()
            nightMeter = NightMeter()
            cancelStackIfNeeded()
            if recordingBusy {
                stopRequested = true
                if movieOutput.isRecording { movieOutput.stopRecording() }
            } else {
                if session.isRunning { session.stopRunning() }
                event(.running(false))
            }
        }
    }

    func changeMode(_ nextMode: CaptureMode, audioAllowed: Bool, stabilize: Bool) {
        queue.async { [self] in
            guard configured, !recordingBusy, stack == nil, photoProcessors.isEmpty else { return }
            self.audioAllowed = audioAllowed
            self.stabilize = stabilize
            do {
                let previous = videoInput.map { displayedZoom($0.device) } ?? 1
                try configureMode(nextMode)
                resetDeviceControls(zoom: previous)
                if mode == .photo, wantsActive { motion.start() } else { motion.stop() }
                publishCapabilities()
            } catch { event(.configurationFailed(error.localizedDescription)) }
        }
    }

    func setPreferences(mirrorSelfies: Bool, stabilize: Bool) {
        queue.async { [self] in
            self.mirrorSelfies = mirrorSelfies
            self.stabilize = stabilize
            guard !recordingBusy else { return }
            configureConnections()
        }
    }

    func selectLens(id: String) { replaceDevice(id: id) }

    func flipCamera() {
        queue.async { [self] in
            guard let current = videoInput?.device, !recordingBusy, stack == nil, photoProcessors.isEmpty else { return }
            let next: AVCaptureDevice?
            if current.position == .front {
                next = rearDeviceID.flatMap { id in devices().first { $0.uniqueID == id } }
                    ?? preferredRearCamera()
            } else {
                rearDeviceID = current.uniqueID
                next = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            }
            guard let next else { event(.controlFailed("没有可切换的摄像头。")); return }
            switchDevice(to: next)
        }
    }

    private func replaceDevice(id: String) {
        queue.async { [self] in
            guard !recordingBusy, stack == nil, photoProcessors.isEmpty,
                  let device = devices().first(where: { $0.uniqueID == id }) else { publishCapabilities(); return }
            switchDevice(to: device)
        }
    }

    private func switchDevice(to device: AVCaptureDevice) {
        guard let old = videoInput, old.device.uniqueID != device.uniqueID else { publishCapabilities(); return }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            session.beginConfiguration()
            if mode == .video, session.canSetSessionPreset(.high) { session.sessionPreset = .high }
            session.removeInput(old)
            if session.canAddInput(input) {
                session.addInput(input)
                videoInput = input
                if device.position == .back { rearDeviceID = device.uniqueID }
            } else {
                session.addInput(old)
            }
            session.commitConfiguration()
            configurePhotoDimensions()
            if mode == .video { try configureVideo() }
            resetDeviceControls()
            configureConnections()
            publishCapabilities()
        } catch { event(.controlFailed(error.localizedDescription)) }
    }

    func updateCaptureRotation(_ angle: CGFloat, deviceID: String) {
        queue.async { [self] in
            guard videoInput?.device.uniqueID == deviceID else { return }
            captureAngle = angle
            // Movie orientation is fixed at recording start; changing its connection mid-file is unsafe.
            if !recordingBusy, stack == nil { configureConnections() }
        }
    }

    // Keep at most one pending value while camera configuration or a lens handoff is busy.
    func setZoom(_ value: Double, deviceID: String, ramp: Bool) {
        let needsDispatch = zoomLock.withLock {
            let empty = nextZoom == nil
            nextZoom = (value, deviceID, ramp)
            return empty
        }
        guard needsDispatch else { return }
        queue.async { [self] in
            let request = zoomLock.withLock {
                defer { nextZoom = nil }
                return nextZoom
            }
            guard let request, let device = videoInput?.device, request.deviceID == device.uniqueID,
                  session.isRunning, stack == nil, photoProcessors.isEmpty,
                  mode != .photo || !nativeBayer(encoding) else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                let target = zoomFactor(for: request.value, device: device)
                if request.ramp {
                    let distance = abs(log2(Double(target / device.videoZoomFactor)))
                    let rate = Float(max(3, min(12, distance / 0.28)))
                    device.ramp(toVideoZoomFactor: target, withRate: rate)
                } else {
                    if device.isRampingVideoZoom { device.cancelVideoZoomRamp() }
                    device.videoZoomFactor = target
                }
            } catch { event(.controlFailed(error.localizedDescription)) }
        }
    }

    private func zoomFactor(for value: Double, device: AVCaptureDevice) -> CGFloat {
        let unit = Double(device.displayVideoZoomFactorMultiplier)
        let factor = value / (unit > 0 ? unit : 1)
        return CGFloat(CameraMath.clamp(factor, lower: Double(device.minAvailableVideoZoomFactor),
                                       upper: Double(device.maxAvailableVideoZoomFactor)))
    }

    private func displayedZoom(_ device: AVCaptureDevice) -> Double {
        Double(device.videoZoomFactor * device.displayVideoZoomFactorMultiplier)
    }

    func focus(at point: CGPoint, locked: Bool) {
        withDevice { device in
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = point }
            if locked, device.isFocusModeSupported(.locked) { device.focusMode = .locked }
            else if device.isFocusModeSupported(.autoFocus) { device.focusMode = .autoFocus }
            // Do not accidentally switch manual exposure back to automatic when focusing.
            if device.exposureMode != .custom {
                if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = point }
                let next: AVCaptureDevice.ExposureMode = locked ? .locked : .continuousAutoExposure
                if device.isExposureModeSupported(next) { device.exposureMode = next }
            }
        }
    }

    func setExposureBias(_ ev: Double) {
        withDevice { device in
            guard device.exposureMode != .custom else { return }
            let bias = Float(CameraMath.clamp(ev, lower: Double(device.minExposureTargetBias), upper: Double(device.maxExposureTargetBias)))
            device.setExposureTargetBias(bias, completionHandler: nil)
        }
    }

    func setManualExposure(iso: Double, seconds: Double) {
        queue.async { [self] in
            guard let device = videoInput?.device, device.isExposureModeSupported(.custom) else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                let limits = shutterLimits(device)
                let duration = CameraMath.clamp(seconds, lower: limits.lowerBound, upper: limits.upperBound)
                let safeISO = CameraMath.clamp(iso, lower: Double(device.activeFormat.minISO), upper: Double(device.activeFormat.maxISO))
                device.setExposureModeCustom(duration: CMTime(seconds: duration, preferredTimescale: 1_000_000_000), iso: Float(safeISO), completionHandler: nil)
            } catch { event(.controlFailed(error.localizedDescription)) }
        }
    }

    func setAutoExposure() {
        withDevice { device in
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.setExposureTargetBias(0, completionHandler: nil)
        }
    }

    func setWhiteBalance(kelvin: Double?) {
        withDevice { device in
            guard let kelvin else {
                if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
                return
            }
            guard device.isLockingWhiteBalanceWithCustomDeviceGainsSupported else { return }
            let temperature = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: Float(CameraMath.clamp(kelvin, lower: 2500, upper: 9000)), tint: 0)
            var gains = device.deviceWhiteBalanceGains(for: temperature)
            let maximum = device.maxWhiteBalanceGain
            gains.redGain = min(max(1, gains.redGain), maximum)
            gains.greenGain = min(max(1, gains.greenGain), maximum)
            gains.blueGain = min(max(1, gains.blueGain), maximum)
            device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
        }
    }

    func resetControls() {
        queue.async { [self] in resetDeviceControls(); publishCapabilities() }
    }

    private func withDevice(_ change: @escaping @Sendable (AVCaptureDevice) -> Void) {
        queue.async { [self] in
            guard let device = videoInput?.device else { return }
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                change(device)
            } catch { event(.controlFailed(error.localizedDescription)) }
        }
    }

    func selectPhoto(_ encoding: PhotoEncoding, size: PhotoSize?) {
        queue.async { [self] in
            guard mode == .photo, stack == nil, photoProcessors.isEmpty else { publishCapabilities(); return }
            if photoEncodings.contains(encoding) { self.encoding = encoding }
            if nativeBayer(self.encoding), let device = videoInput?.device,
               (try? device.lockForConfiguration()) != nil {
                device.videoZoomFactor = 1
                device.unlockForConfiguration()
            }
            if let size, outputSizes.contains(size) { selectedSize = size }
            if selectedSize.map(outputSizes.contains) != true { selectedSize = photoSizes.first }
            publishCapabilities()
        }
    }

    func takePhoto(flash: FlashChoice) {
        queue.async { [self] in
            guard session.isRunning, mode == .photo, !recordingBusy else {
                event(.photo(.failure(CaptureFailure.notRunning))); return
            }
            guard photoProcessors.isEmpty, stack == nil else {
                event(.photo(.failure(CaptureFailure.busy))); return
            }
            configureConnections()
            if let device = videoInput?.device {
                if device.isRampingVideoZoom { stopZoomRamp(device) }
                let seconds = nightDuration(device, flash: flash)
                if seconds > 0 {
                    let size = selectedSize.map { Int(max($0.width, $0.height)) } ?? 3072
                    let supported = motion.stability == .supported
                    stack = ExposureStack(seconds: seconds, encoding: encoding, longEdge: min(3072, size),
                                          supported: supported, ev: nightMeter.ev ?? 3)
                    event(.nightStarted(Date(), seconds))
                    if device.exposureMode == .continuousAutoExposure, (try? device.lockForConfiguration()) != nil {
                        let format = device.activeFormat
                        let target = CMTime(value: 1, timescale: supported ? 6 : 30)
                        if format.minExposureDuration.isNumeric, format.maxExposureDuration.isNumeric,
                           format.minExposureDuration <= format.maxExposureDuration {
                            device.activeMaxExposureDuration = min(format.maxExposureDuration, max(format.minExposureDuration, target))
                            adjustedExposureLimit = true
                        }
                        device.unlockForConfiguration()
                    }
                }
            }
            captureFrame(flash: flash, series: stack)
        }
    }

    private func stopZoomRamp(_ device: AVCaptureDevice) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        device.cancelVideoZoomRamp()
        device.unlockForConfiguration()
    }

    private func nightDuration(_ device: AVCaptureDevice, flash: FlashChoice) -> Int {
        guard NightMeter.permitsStack(mode: mode, encoding: encoding, flash: flash,
                                     manual: device.exposureMode == .custom, canFlash: device.hasFlash),
              !device.isRampingVideoZoom, stack == nil else { return 0 }
        return nightMeter.duration(stability: motion.stability, zoom: displayedZoom(device))
    }

    private func captureFrame(flash: FlashChoice, series: ExposureStack?) {
        let type = series == nil ? encoding : .jpeg
        let settings: AVCapturePhotoSettings
        if type == .raw {
            guard let rawPixel else { event(.photo(.failure(CaptureFailure.cannotConfigure))); return }
            settings = AVCapturePhotoSettings(rawPixelFormatType: rawPixel)
            settings.photoQualityPrioritization = AVCapturePhotoOutput.isAppleProRAWPixelFormat(rawPixel) ? .balanced : .speed
        } else {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: type == .heif ? AVVideoCodecType.hevc : .jpeg])
            settings.photoQualityPrioritization = series == nil ? .quality : .balanced
        }
        let desiredSize = series == nil ? selectedSize : photoSizes.first
        let sensorSize = desiredSize.flatMap { selected in photoSizes.first { $0.area >= selected.area } }
        let resizeEdge: Int? = series == nil && type != .raw && desiredSize != sensorSize
            ? desiredSize.map { Int(max($0.width, $0.height)) } : nil
        if let size = sensorSize, !nativeBayer(type) {
            settings.maxPhotoDimensions = CMVideoDimensions(width: size.width, height: size.height)
        }
        let desired: AVCaptureDevice.FlashMode = series != nil || type == .raw || flash == .off ? .off : flash == .on ? .on : .auto
        if photoOutput.supportedFlashModes.contains(desired) { settings.flashMode = desired }
        let id = settings.uniqueID
        let ext = type == .raw ? "dng" : type == .heif ? "heic" : "jpg"
        let isStackFrame = series != nil
        let processor = PhotoProcessor(fileExtension: ext) { [weak self, series] result in
            guard let self else { return }
            self.queue.async {
                self.photoProcessors.removeValue(forKey: id)
                if !isStackFrame {
                    if let resizeEdge {
                        self.event(.photo(result.flatMap { photo in Result { try photo.resized(longEdge: resizeEdge) } }))
                    } else { self.event(.photo(result)) }
                    return
                }
                guard let series, self.stack === series else {
                    self.event(.stackCancelled)
                    return
                }
                self.processNightFrame(result, series: series)
            }
        }
        photoProcessors[id] = processor
        photoOutput.capturePhoto(with: settings, delegate: processor)
    }

    private func processNightFrame(_ result: Result<CapturedPhoto, Error>, series: ExposureStack) {
        processing.async { [self] in
            let failed: Bool
            switch result {
            case .success(let frame):
                autoreleasepool { series.add(frame.data) }
                failed = false
            case .failure:
                failed = true
            }
            let finish = failed || series.shouldFinish(stability: motion.stability)
            let photo: Result<CapturedPhoto, Error>? = finish ? Result { try series.finish() } : nil
            queue.async { [self] in
                guard stack === series else { return }
                if let photo {
                    clearStack()
                    event(.photo(photo))
                } else if session.isRunning, wantsActive {
                    captureFrame(flash: .off, series: series)
                } else {
                    cancelStackIfNeeded()
                }
            }
        }
    }

    private func clearStack() {
        stack = nil
        if adjustedExposureLimit, let device = videoInput?.device,
           (try? device.lockForConfiguration()) != nil {
            device.activeMaxExposureDuration = .invalid
            device.unlockForConfiguration()
        }
        adjustedExposureLimit = false
        configureConnections()
    }

    func cancelStack() { queue.async { [self] in cancelStackIfNeeded() } }

    private func cancelStackIfNeeded() {
        guard stack != nil else { return }
        clearStack()
        if photoProcessors.isEmpty { event(.stackCancelled) }
    }

    func startRecording() {
        queue.async { [self] in
            guard session.isRunning, mode == .video, !recordingBusy else {
                event(.movie(.failure(CaptureFailure.notRunning))); return
            }
            recordingBusy = true
            stopRequested = false
            configureConnections()
            guard let connection = movieOutput.connection(with: .video),
                  movieOutput.availableVideoCodecTypes.contains(codec) else {
                recordingBusy = false
                event(.movie(.failure(CaptureFailure.cannotConfigure)))
                return
            }
            if let device = videoInput?.device, device.activePrimaryConstituentDeviceSwitchingBehavior != .unsupported {
                movieOutput.isPrimaryConstituentDeviceSwitchingBehaviorForRecordingEnabled = false
            }
            movieOutput.setOutputSettings([AVVideoCodecKey: codec], for: connection)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
            movieOutput.startRecording(to: url, recordingDelegate: self)
        }
    }

    func stopRecording() {
        queue.async { [self] in
            guard recordingBusy else { return }
            stopRequested = true
            if movieOutput.isRecording { movieOutput.stopRecording() }
        }
    }

    private func configure() throws {
        guard let device = preferredRearCamera() ?? AVCaptureDevice.default(for: .video) else { throw CaptureFailure.noCamera }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        guard session.canAddInput(input), session.canAddOutput(photoOutput) else {
            session.commitConfiguration(); throw CaptureFailure.cannotConfigure
        }
        session.addInput(input)
        session.addOutput(photoOutput)
        videoInput = input
        rearDeviceID = device.uniqueID
        session.sessionPreset = .photo
        photoOutput.maxPhotoQualityPrioritization = .quality
        session.commitConfiguration()
        configured = true
        configurePhotoDimensions()
        resetDeviceControls()
        configureConnections()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(250))
        timer.setEventHandler { [weak self] in self?.publishMetering() }
        meterTimer = timer
        timer.resume()
    }

    private func configureMode(_ next: CaptureMode) throws {
        session.beginConfiguration()
        if next == .photo {
            if session.outputs.contains(movieOutput) { session.removeOutput(movieOutput) }
            if let audioInput { session.removeInput(audioInput); self.audioInput = nil }
            session.sessionPreset = .photo
            if !session.outputs.contains(photoOutput) {
                guard session.canAddOutput(photoOutput) else {
                    session.commitConfiguration()
                    throw CaptureFailure.cannotConfigure
                }
                session.addOutput(photoOutput)
            }
        } else {
            if session.outputs.contains(photoOutput) { session.removeOutput(photoOutput) }
            if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
            if !session.outputs.contains(movieOutput) {
                guard session.canAddOutput(movieOutput) else {
                    session.sessionPreset = .photo
                    if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
                    session.commitConfiguration()
                    throw CaptureFailure.cannotConfigure
                }
                session.addOutput(movieOutput)
            }
            if audioAllowed, audioInput == nil, let microphone = AVCaptureDevice.default(for: .audio),
               let input = try? AVCaptureDeviceInput(device: microphone), session.canAddInput(input) {
                session.addInput(input)
                audioInput = input
            } else if !audioAllowed, let audioInput {
                session.removeInput(audioInput)
                self.audioInput = nil
            }
        }
        mode = next
        session.commitConfiguration()
        configurePhotoDimensions()
        if next == .video { try configureVideo() }
        configureConnections()
    }

    private func configureConnections() {
        guard let device = videoInput?.device else { return }
        for output: AVCaptureOutput in [photoOutput, movieOutput] {
            guard let connection = output.connection(with: .video) else { continue }
            if connection.isVideoRotationAngleSupported(captureAngle) { connection.videoRotationAngle = captureAngle }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = device.position == .front && mirrorSelfies
            }
            if output === movieOutput, connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = stabilize && device.activeFormat.isVideoStabilizationModeSupported(.standard) ? .standard : .off
            }
        }
    }

    private func resetDeviceControls(zoom: Double = 1) {
        nightMeter = NightMeter()
        guard let device = videoInput?.device else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if device.isRampingVideoZoom { device.cancelVideoZoomRamp() }
            if device.activePrimaryConstituentDeviceSwitchingBehavior != .unsupported {
                device.setPrimaryConstituentDeviceSwitchingBehavior(.auto, restrictedSwitchingBehaviorConditions: [])
            }
            let bayer = mode == .photo && nativeBayer(encoding)
            device.videoZoomFactor = bayer ? 1 : zoomFactor(for: zoom, device: device)
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.setExposureTargetBias(0, completionHandler: nil)
        } catch { event(.controlFailed(error.localizedDescription)) }
    }

    private func preferredRearCamera() -> AVCaptureDevice? {
        for type: AVCaptureDevice.DeviceType in [.builtInTripleCamera, .builtInDualWideCamera,
                                                .builtInDualCamera, .builtInWideAngleCamera] {
            if let camera = AVCaptureDevice.default(type, for: .video, position: .back) { return camera }
        }
        return nil
    }

    private func devices() -> [AVCaptureDevice] {
        var cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera,
            .builtInTelephotoCamera], mediaType: .video, position: .unspecified).devices
        if let automatic = preferredRearCamera(), automatic.isVirtualDevice {
            cameras.insert(automatic, at: 0)
        }
        return cameras
    }

    private func shutterLimits(_ device: AVCaptureDevice) -> ClosedRange<Double> {
        let format = device.activeFormat
        return CameraMath.exposureLimits(minimum: CMTimeGetSeconds(format.minExposureDuration), maximum: CMTimeGetSeconds(format.maxExposureDuration), frameDuration: mode == .video ? CMTimeGetSeconds(device.activeVideoMaxFrameDuration) : nil)
    }

    private func publishCapabilities() {
        guard let device = videoInput?.device else { return }
        var result = CameraCapabilities()
        result.mode = mode
        result.deviceID = device.uniqueID
        let ordered = devices().filter { $0.position == device.position }.sorted { $0.activeFormat.videoFieldOfView > $1.activeFormat.videoFieldOfView }
        result.lenses = ordered.map {
            let title = $0.isVirtualDevice ? "自动切换" : $0.position == .front ? "前置" : $0.deviceType == .builtInUltraWideCamera ? "超广角" : $0.deviceType == .builtInTelephotoCamera ? "长焦" : "主摄"
            return LensOption(id: $0.uniqueID, title: title, isFront: $0.position == .front)
        }
        result.isFront = device.position == .front
        result.hasFlash = device.hasFlash
        result.canUseManualExposure = device.isExposureModeSupported(.custom)
        result.canUseManualWhiteBalance = device.isLockingWhiteBalanceWithCustomDeviceGainsSupported
        result.minISO = Double(device.activeFormat.minISO)
        result.maxISO = Double(device.activeFormat.maxISO)
        let limits = shutterLimits(device)
        result.minShutter = limits.lowerBound
        result.maxShutter = limits.upperBound
        result.minEV = max(-3, Double(device.minExposureTargetBias))
        result.maxEV = min(3, Double(device.maxExposureTargetBias))
        let fixed = mode == .photo && nativeBayer(encoding)
        result.zoomScale = ZoomScale(minimumFactor: Double(device.minAvailableVideoZoomFactor),
                                     maximumFactor: fixed ? 1 : Double(device.maxAvailableVideoZoomFactor),
                                     multiplier: Double(device.displayVideoZoomFactorMultiplier),
                                     switchFactors: device.virtualDeviceSwitchOverVideoZoomFactors.map { $0.doubleValue })
        result.currentZoom = displayedZoom(device)
        result.hasAudio = audioInput != nil
        let connection = movieOutput.connection(with: .video)
        result.canStabilizeVideo = connection?.isVideoStabilizationSupported == true && device.activeFormat.isVideoStabilizationModeSupported(.standard)
        result.isVideoStabilized = connection?.activeVideoStabilizationMode != .off && connection != nil
        if mode == .photo {
            result.encodings = photoEncodings
            result.encoding = encoding
            result.sizes = nativeBayer(encoding) ? [] : outputSizes
            result.size = selectedSize
            let rawLabel = rawPixel.map { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) } == true ? "ProRAW" : "RAW"
            let name = encoding == .raw ? rawLabel : encoding.rawValue
            result.formatLabel = "\(name) · \(nativeBayer(encoding) ? "原生" : selectedSize?.label ?? "自动")"
        } else {
            result.videoOptions = specs(for: device)
            result.videoSpec = spec
            result.codecs = Self.codecNames.filter { codecFormats[$0.0] != nil }.map { $0.1 }
            result.codec = Self.codecNames.first { $0.0 == codec }?.1 ?? codec.rawValue
            result.formatLabel = "\(spec.title) · \(result.codec)"
        }
        event(.device(device, result))
        publishMetering()
    }

    private func publishMetering() {
        guard session.isRunning, let device = videoInput?.device else { return }
        let values = device.temperatureAndTintValues(for: device.deviceWhiteBalanceGains)
        let iso = Double(device.iso)
        let shutter = CMTimeGetSeconds(device.exposureDuration)
        if mode == .photo, stack == nil, !device.isRampingVideoZoom {
            let camera = device.activePrimaryConstituent ?? device
            nightMeter.update(iso: iso, shutter: shutter, aperture: Double(camera.lensAperture),
                              offset: Double(device.exposureTargetOffset), bias: Double(device.exposureTargetBias))
        }
        event(.metering(CameraMetering(iso: iso, shutter: shutter, kelvin: Double(values.temperature),
                                       zoom: displayedZoom(device), nightSeconds: nightDuration(device, flash: .off),
                                       ramping: device.isRampingVideoZoom)))
    }

    private func observeSession() {
        let center = NotificationCenter.default
        observations.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                self.cancelStackIfNeeded()
                self.motion.stop()
                self.event(.interrupted("相机暂时被系统或其他 App 占用，恢复后可继续拍摄。"))
                if self.recordingBusy {
                    self.stopRequested = true
                    if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
                }
            }
        })
        observations.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                if self.wantsActive, self.mode == .photo { self.motion.start() }
                self.event(.interrupted(nil))
                if self.wantsActive, !self.session.isRunning { self.session.startRunning() }
                self.event(.running(self.session.isRunning))
            }
        })
        observations.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
            guard let self else { return }
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            self.queue.async {
                self.cancelStackIfNeeded()
                if error?.code == .mediaServicesWereReset, self.wantsActive {
                    if !self.session.isRunning { self.session.startRunning() }
                    self.event(.running(self.session.isRunning))
                    self.publishCapabilities()
                } else {
                    self.event(.configurationFailed(error?.localizedDescription ?? "相机发生系统错误，请重试。"))
                }
            }
        })
    }
}

extension CameraEngine: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        queue.async { [self] in
            event(.recordingStarted(Date()))
            if stopRequested || !wantsActive { movieOutput.stopRecording() }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        queue.async { [self] in
            recordingBusy = false
            stopRequested = false
            let nsError = error as NSError?
            let usable = error == nil || (nsError?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true)
            if usable { event(.movie(.success(outputFileURL))) }
            else {
                try? FileManager.default.removeItem(at: outputFileURL)
                event(.movie(.failure(error ?? CaptureFailure.noPhotoData)))
            }
            if !wantsActive, session.isRunning { session.stopRunning(); event(.running(false)) }
        }
    }
}

private extension CameraEngine {
    var rawPixel: OSType? {
        let formats = photoOutput.availableRawPhotoPixelFormatTypes
        return formats.first(where: AVCapturePhotoOutput.isAppleProRAWPixelFormat)
            ?? formats.first(where: AVCapturePhotoOutput.isBayerRAWPixelFormat)
    }

    func nativeBayer(_ type: PhotoEncoding) -> Bool {
        type == .raw && rawPixel.map(AVCapturePhotoOutput.isBayerRAWPixelFormat) == true
    }

    var photoEncodings: [PhotoEncoding] {
        var options: [PhotoEncoding] = [.jpeg]
        if photoOutput.availablePhotoCodecTypes.contains(.hevc) { options.append(.heif) }
        if rawPixel != nil { options.append(.raw) }
        return options
    }

    var photoSizes: [PhotoSize] {
        guard let device = videoInput?.device else { return [] }
        // 24 MP requires deferred PhotoKit delivery; here we save an immediate local original.
        return device.activeFormat.supportedMaxPhotoDimensions.map { PhotoSize(width: $0.width, height: $0.height) }
            .filter { !(23_000_000...25_000_000).contains($0.area) }.sorted { $0.area < $1.area }
    }

    var outputSizes: [PhotoSize] {
        let native = photoSizes
        guard encoding != .raw, let base = native.first, base.width >= 2048 else { return native }
        let smaller = PhotoSize(width: base.width / 2, height: base.height / 2)
        return [smaller] + native
    }

    func configurePhotoDimensions() {
        guard mode == .photo, let largest = photoSizes.last else { return }
        if photoOutput.isAppleProRAWSupported { photoOutput.isAppleProRAWEnabled = true }
        photoOutput.maxPhotoDimensions = CMVideoDimensions(width: largest.width, height: largest.height)
        if !photoEncodings.contains(encoding) { encoding = .jpeg }
        if selectedSize.map(outputSizes.contains) != true { selectedSize = photoSizes.first }
    }

    static let codecNames: [(AVVideoCodecType, String)] = [
        (.hevc, "HEVC"), (.h264, "H.264"), (.proRes422, "ProRes 422"),
        (.proRes422HQ, "ProRes HQ"), (.proRes422LT, "ProRes LT"), (.proRes422Proxy, "ProRes Proxy")
    ]

    func movieFormats(_ device: AVCaptureDevice) -> [AVCaptureDevice.Format] {
        device.formats.filter { !$0.unsupportedCaptureOutputClasses.contains { $0 == AVCaptureMovieFileOutput.self } }
    }

    func supports(_ rate: Int, format: AVCaptureDevice.Format) -> Bool {
        format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(rate) && $0.maxFrameRate >= Double(rate) }
    }

    func specs(for device: AVCaptureDevice) -> [VideoSpec] {
        var options = Set<VideoSpec>()
        for format in movieFormats(device) {
            let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard [720, 1080, 2160].contains(Int(d.height)), d.width * 9 == d.height * 16 else { continue }
            for rate in [24, 30, 60, 120] where supports(rate, format: format) {
                options.insert(VideoSpec(height: Int(d.height), fps: rate))
            }
        }
        return options.sorted { ($0.height, $0.fps) < ($1.height, $1.fps) }
    }

    func configureVideo() throws {
        guard let device = videoInput?.device else { throw CaptureFailure.noCamera }
        let choices = specs(for: device)
        if !choices.contains(spec) {
            guard let fallback = choices.first(where: { $0.height == 1080 && $0.fps == 30 }) ?? choices.first else {
                throw CaptureFailure.cannotConfigure
            }
            spec = fallback
        }
        // Probe each matching pixel layout. ProRes may appear only on a 4:2:2 format.
        var seen = Set<FourCharCode>()
        var options: [AVVideoCodecType: AVCaptureDevice.Format] = [:]
        for format in movieFormats(device) {
            let description = format.formatDescription
            let d = CMVideoFormatDescriptionGetDimensions(description)
            guard Int(d.height) == spec.height, d.width * 9 == d.height * 16, supports(spec.fps, format: format),
                  seen.insert(CMFormatDescriptionGetMediaSubType(description)).inserted else { continue }
            try apply(format, rate: spec.fps, to: device)
            for candidate in movieOutput.availableVideoCodecTypes where options[candidate] == nil {
                options[candidate] = format
            }
        }
        guard let available = Self.codecNames.map({ $0.0 }).first(where: { options[$0] != nil }) else {
            throw CaptureFailure.cannotConfigure
        }
        if options[codec] == nil { codec = available }
        guard let selected = options[codec] else { throw CaptureFailure.cannotConfigure }
        try apply(selected, rate: spec.fps, to: device)
        codecFormats = options
    }

    func apply(_ format: AVCaptureDevice.Format, rate: Int, to device: AVCaptureDevice) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.activeFormat !== format { device.activeFormat = format }
        if device.isAutoVideoFrameRateEnabled { device.isAutoVideoFrameRateEnabled = false }
        let duration = CMTime(value: 1, timescale: CMTimeScale(rate))
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
    }
}

extension CameraEngine {
    func selectVideo(_ requested: VideoSpec, codec name: String) {
        queue.async { [self] in
            guard mode == .video, !recordingBusy else { publishCapabilities(); return }
            do {
                let selected = Self.codecNames.first { $0.1 == name }?.0 ?? .hevc
                if requested == spec, let format = codecFormats[selected], let device = videoInput?.device {
                    try apply(format, rate: spec.fps, to: device)
                    codec = selected
                } else {
                    spec = requested
                    codec = selected
                    try configureVideo()
                }
                resetDeviceControls()
                configureConnections()
                publishCapabilities()
            } catch { event(.configurationFailed(error.localizedDescription)) }
        }
    }
}
