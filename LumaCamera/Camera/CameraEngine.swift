@preconcurrency import AVFoundation
import Foundation

enum CameraEvent: @unchecked Sendable {
    case running(Bool)
    case device(AVCaptureDevice, CameraCapabilities)
    case metering(CameraMetering)
    case photo(Result<CapturedPhoto, Error>)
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
    private var quality: VideoQuality = .hd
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
                event(.running(session.isRunning))
                publishCapabilities()
            } catch { event(.configurationFailed(error.localizedDescription)) }
        }
    }

    func suspend() {
        queue.async { [self] in
            wantsActive = false
            if recordingBusy {
                stopRequested = true
                if movieOutput.isRecording { movieOutput.stopRecording() }
            } else {
                if session.isRunning { session.stopRunning() }
                event(.running(false))
            }
        }
    }

    func changeMode(_ nextMode: CaptureMode, audioAllowed: Bool, quality: VideoQuality, stabilize: Bool) {
        queue.async { [self] in
            guard configured, !recordingBusy, photoProcessors.isEmpty else { return }
            self.audioAllowed = audioAllowed
            self.quality = quality
            self.stabilize = stabilize
            do {
                try configureMode(nextMode)
                resetDeviceControls()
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
            guard let current = videoInput?.device, !recordingBusy, photoProcessors.isEmpty else { return }
            let next: AVCaptureDevice?
            if current.position == .front {
                next = rearDeviceID.flatMap { id in devices().first { $0.uniqueID == id } }
                    ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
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
            guard !recordingBusy, photoProcessors.isEmpty,
                  let device = devices().first(where: { $0.uniqueID == id }) else { return }
            switchDevice(to: device)
        }
    }

    private func switchDevice(to device: AVCaptureDevice) {
        guard let old = videoInput, old.device.uniqueID != device.uniqueID else { return }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            session.beginConfiguration()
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
            configureFrameRate()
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
            if !recordingBusy { configureConnections() }
        }
    }

    func setZoom(_ value: Double) {
        withDevice { device in
            let upper = min(Double(device.activeFormat.videoMaxZoomFactor), 8)
            device.videoZoomFactor = CGFloat(CameraMath.clamp(value, lower: 1, upper: upper))
        }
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

    func takePhoto(flash: FlashChoice) {
        queue.async { [self] in
            guard session.isRunning, mode == .photo, !recordingBusy else {
                event(.photo(.failure(CaptureFailure.notRunning))); return
            }
            guard photoProcessors.isEmpty else { event(.photo(.failure(CaptureFailure.busy))); return }
            configureConnections()
            let useHEVC = photoOutput.availablePhotoCodecTypes.contains(.hevc)
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: useHEVC ? AVVideoCodecType.hevc : .jpeg])
            settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
            settings.photoQualityPrioritization = .balanced
            let desired: AVCaptureDevice.FlashMode = flash == .off ? .off : flash == .on ? .on : .auto
            if photoOutput.supportedFlashModes.contains(desired) { settings.flashMode = desired }
            let identifier = settings.uniqueID
            let processor = PhotoProcessor(fileExtension: useHEVC ? "heic" : "jpg") { [weak self] result in
                guard let self else { return }
                self.queue.async {
                    self.photoProcessors.removeValue(forKey: identifier)
                    self.event(.photo(result))
                }
            }
            photoProcessors[identifier] = processor
            photoOutput.capturePhoto(with: settings, delegate: processor)
        }
    }

    func startRecording() {
        queue.async { [self] in
            guard session.isRunning, mode == .video, !recordingBusy else {
                event(.movie(.failure(CaptureFailure.notRunning))); return
            }
            recordingBusy = true
            stopRequested = false
            configureConnections()
            if let connection = movieOutput.connection(with: .video), movieOutput.availableVideoCodecTypes.contains(.hevc) {
                movieOutput.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.hevc], for: connection)
            }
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
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video) else { throw CaptureFailure.noCamera }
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
        } else {
            let requested: AVCaptureSession.Preset = quality == .ultraHD ? .hd4K3840x2160 : .hd1920x1080
            session.sessionPreset = session.canSetSessionPreset(requested) ? requested : .high
            if !session.outputs.contains(movieOutput) {
                guard session.canAddOutput(movieOutput) else {
                    session.sessionPreset = .photo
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
        configureFrameRate()
        configureConnections()
    }

    private func configurePhotoDimensions() {
        guard let device = videoInput?.device else { return }
        let choices = device.activeFormat.supportedMaxPhotoDimensions.sorted {
            Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
        }
        // Prefer up to 24 MP for a responsive daily camera; never advertise unsupported resolution.
        if let dimensions = choices.last(where: { Int64($0.width) * Int64($0.height) <= 24_500_000 }) ?? choices.first {
            photoOutput.maxPhotoDimensions = dimensions
        }
    }

    private func configureFrameRate() {
        guard mode == .video, let device = videoInput?.device,
              device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }) else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
            device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
        } catch { event(.controlFailed(error.localizedDescription)) }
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

    private func resetDeviceControls() {
        guard let device = videoInput?.device else { return }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.videoZoomFactor = 1
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            device.setExposureTargetBias(0, completionHandler: nil)
        } catch { event(.controlFailed(error.localizedDescription)) }
    }

    private func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera], mediaType: .video, position: .unspecified).devices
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
            let title = $0.position == .front ? "前置" : $0.deviceType == .builtInUltraWideCamera ? "超广角" : $0.deviceType == .builtInTelephotoCamera ? "长焦" : "主摄"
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
        result.maxZoom = min(8, Double(device.activeFormat.videoMaxZoomFactor))
        result.hasAudio = audioInput != nil
        let connection = movieOutput.connection(with: .video)
        result.canStabilizeVideo = connection?.isVideoStabilizationSupported == true && device.activeFormat.isVideoStabilizationModeSupported(.standard)
        result.isVideoStabilized = connection?.activeVideoStabilizationMode != .off && connection != nil
        if mode == .photo {
            let dimensions = photoOutput.maxPhotoDimensions
            let megapixels = Double(dimensions.width) * Double(dimensions.height) / 1_000_000
            let codec = photoOutput.availablePhotoCodecTypes.contains(.hevc) ? "HEIF" : "JPEG"
            result.formatLabel = "\(codec) · \(Int(megapixels.rounded())) MP"
        } else {
            let dimensions = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            let label = dimensions.width >= 3840 ? "4K" : dimensions.width >= 1920 ? "1080p" : "\(dimensions.height)p"
            let seconds = CMTimeGetSeconds(device.activeVideoMinFrameDuration)
            let fps = seconds > 0 && seconds.isFinite ? Int((1 / seconds).rounded()) : 30
            result.formatLabel = "\(label) · \(fps) fps"
        }
        event(.device(device, result))
        publishMetering()
    }

    private func publishMetering() {
        guard session.isRunning, let device = videoInput?.device else { return }
        let values = device.temperatureAndTintValues(for: device.deviceWhiteBalanceGains)
        event(.metering(CameraMetering(iso: Double(device.iso), shutter: CMTimeGetSeconds(device.exposureDuration), kelvin: Double(values.temperature), zoom: Double(device.videoZoomFactor))))
    }

    private func observeSession() {
        let center = NotificationCenter.default
        observations.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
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
                self.event(.interrupted(nil))
                if self.wantsActive, !self.session.isRunning { self.session.startRunning() }
                self.event(.running(self.session.isRunning))
            }
        })
        observations.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
            guard let self else { return }
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            self.queue.async {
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
