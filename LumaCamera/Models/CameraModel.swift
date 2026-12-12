@preconcurrency import AVFoundation
import Combine
import SwiftUI
import UIKit

@MainActor
final class CameraModel: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var isPreparing = false
    @Published private(set) var cameraDenied = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var capabilities = CameraCapabilities()
    @Published private(set) var metering = CameraMetering()
    @Published private(set) var activeDevice: AVCaptureDevice?
    @Published private(set) var mode: CaptureMode = .photo
    @Published private(set) var isCapturing = false
    @Published private(set) var isSwitching = false
    @Published private(set) var isRecording = false
    @Published private(set) var isRecordingTransition = false
    @Published private(set) var recordingStartedAt: Date?
    @Published private(set) var countdown: Int?
    @Published private(set) var items: [CaptureItem] = []
    @Published private(set) var exportingIDs: Set<UUID> = []
    @Published var alert: CameraAlert?
    @Published var toast: String?
    @Published var flash: FlashChoice = .off
    @Published var timerSeconds = 0
    @Published var showPro = false
    @Published var selectedControl: ProControl?
    @Published private(set) var manualExposure = false
    @Published private(set) var manualWhiteBalance = false
    @Published private(set) var manualISO: Double = 100
    @Published private(set) var manualShutter: Double = 1.0 / 125
    @Published private(set) var whiteBalance: Double = 5200
    @Published private(set) var ev: Double = 0
    @Published var focusLocked = false
    @Published var showCaptureFlash = false
    @Published var gridEnabled = UserDefaults.standard.object(forKey: "gridEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(gridEnabled, forKey: "gridEnabled") }
    }
    @Published var autoSaveToPhotos = UserDefaults.standard.object(forKey: "autoSaveToPhotos") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoSaveToPhotos, forKey: "autoSaveToPhotos") }
    }
    @Published var mirrorSelfies = UserDefaults.standard.bool(forKey: "mirrorSelfies") {
        didSet { UserDefaults.standard.set(mirrorSelfies, forKey: "mirrorSelfies") }
    }
    @Published var videoStabilization = UserDefaults.standard.object(forKey: "videoStabilization") as? Bool ?? true {
        didSet { UserDefaults.standard.set(videoStabilization, forKey: "videoStabilization") }
    }
    @Published private(set) var captureSeconds = 0
    @Published private(set) var stackStarted: Date?
    var nightSeconds: Int {
        guard NightMeter.permitsStack(mode: mode, encoding: capabilities.encoding, flash: flash,
                                     manual: manualExposure, canFlash: capabilities.hasFlash) else { return 0 }
        return stackStarted == nil ? metering.nightSeconds : captureSeconds
    }

    var zoomEnabled: Bool {
        isRunning && !isPreparing && !isCapturing && !isSwitching && !isRecordingTransition &&
            countdown == nil && statusMessage == nil && capabilities.zoomScale.maximum > capabilities.zoomScale.minimum
    }

    lazy var zoom = ZoomDriver { [weak self] value, deviceID, ramp in
        guard let self, self.zoomEnabled else { return }
        self.engine.setZoom(value, deviceID: deviceID, ramp: ramp)
    }

    func chooseVideo(_ spec: VideoSpec, codec: String? = nil) {
        guard !controlsLocked else { return }
        zoom.stop()
        isSwitching = true
        clearManualState()
        engine.selectVideo(spec, codec: codec ?? capabilities.codec)
    }

    func choosePhoto(_ encoding: PhotoEncoding, size: PhotoSize?) {
        guard !controlsLocked else { return }
        zoom.stop()
        isSwitching = true
        engine.selectPhoto(encoding, size: size)
    }

    private let store = MediaStore()
    let lutFiles = LUTFiles()
    @Published private(set) var grade: LUTGrade?
    @Published private(set) var loadingGrade = false
    private var restoredGrade = false
    private var shutterGrade: LUTGrade?

    var photoGrade: LUTGrade? {
        guard mode == .photo, capabilities.encoding != .raw, let grade, grade.strength > 0 else { return nil }
        return grade
    }

    func setGrade(_ value: LUTGrade?) {
        grade = value
        UserDefaults.standard.set(value?.name, forKey: "lutFilename")
        UserDefaults.standard.set(value?.strength, forKey: "lutStrength")
    }

    private func restoreGrade() async {
        guard !restoredGrade else { return }
        restoredGrade = true
        guard let name = UserDefaults.standard.string(forKey: "lutFilename") else { return }
        loadingGrade = true
        defer { loadingGrade = false }
        do {
            let cube = try await lutFiles.load(name)
            let amount = UserDefaults.standard.object(forKey: "lutStrength") as? Double ?? 1
            grade = LUTGrade(name: name, cube: cube, strength: CameraMath.clamp(amount, lower: 0, upper: 1))
        } catch {
            setGrade(nil)
            showToast("上次的 LUT 无法读取，已恢复原色")
        }
    }

    func saveGradedCopy(_ item: CaptureItem, grade: LUTGrade) async throws {
        guard !exportingIDs.contains(item.id) else { throw CaptureFailure.busy }
        exportingIDs.insert(item.id)
        defer { exportingIDs.remove(item.id) }
        let newItem = try await LUTRenderer.shared.copy(of: item, grade: grade, into: store)
        await finishSaving(newItem)
    }

    private func savePhoto(_ photo: CapturedPhoto, applying selected: LUTGrade?) async throws {
        var result = photo
        var fallback = false
        if let selected {
            do { result = try await LUTRenderer.shared.photo(photo, grade: selected) }
            catch { fallback = true }
        }
        await finishSaving(try await store.store(photo: result))
        if fallback { alert = CameraAlert(title: "已保存原色照片", message: "本次 LUT 调色失败，可以在作品中重试。") }
    }

    private var authorizationInProgress = false
    private var inForeground = true
    private var countdownTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var microphoneAllowed = false

    lazy var engine = CameraEngine { [weak self] event in
        Task { @MainActor [weak self] in self?.handle(event) }
    }

    var controlsLocked: Bool { isCapturing || isSwitching || isRecording || isRecordingTransition || countdown != nil }
    var canCapture: Bool { isRunning && !isPreparing && statusMessage == nil && !isCapturing && !isSwitching && !isRecordingTransition }

    func activate() async {
        inForeground = true
        guard !authorizationInProgress else { return }
        authorizationInProgress = true
        defer { authorizationInProgress = false }
        isPreparing = true
        await restoreGrade()
        var permission = AVCaptureDevice.authorizationStatus(for: .video)
        if permission == .notDetermined {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            permission = granted ? .authorized : .denied
        }
        cameraDenied = permission != .authorized
        guard !cameraDenied else {
            isPreparing = false
            statusMessage = "允许相机权限后，即可开始拍摄。"
            return
        }
        guard inForeground else { isPreparing = false; return }
        statusMessage = nil
        engine.setPreferences(mirrorSelfies: mirrorSelfies, stabilize: videoStabilization)
        if mode == .video {
            microphoneAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            engine.changeMode(.video, audioAllowed: microphoneAllowed, stabilize: videoStabilization)
            clearManualState()
        }
        engine.activate()
        do { items = try await store.load() }
        catch { alert = CameraAlert(title: "无法读取作品", message: error.localizedDescription) }
    }

    func suspend() {
        inForeground = false
        zoom.stop()
        cancelCountdown()
        if isRecording || isRecordingTransition { beginBackgroundWork() }
        engine.suspend()
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdown = nil
    }

    func changeMode(_ next: CaptureMode) {
        guard next != mode, !controlsLocked, isRunning else { return }
        zoom.stop()
        isSwitching = true
        Task {
            if next == .video {
                var permission = AVCaptureDevice.authorizationStatus(for: .audio)
                if permission == .notDetermined {
                    let granted = await AVCaptureDevice.requestAccess(for: .audio)
                    permission = granted ? .authorized : .denied
                }
                microphoneAllowed = permission == .authorized
                if !microphoneAllowed { showToast("麦克风未授权，将录制无声视频") }
            }
            guard inForeground else { isSwitching = false; return }
            mode = next
            clearManualState()
            engine.changeMode(next, audioAllowed: microphoneAllowed, stabilize: videoStabilization)
        }
    }

    func selectLens(_ lens: LensOption) {
        guard !controlsLocked, isRunning, lens.id != capabilities.deviceID else { return }
        zoom.stop()
        isSwitching = true
        clearManualState()
        engine.selectLens(id: lens.id)
    }

    func flipCamera() {
        guard !controlsLocked, isRunning else { return }
        zoom.stop()
        isSwitching = true
        clearManualState()
        engine.flipCamera()
    }

    func applyPreferences() {
        guard !controlsLocked else { return }
        engine.setPreferences(mirrorSelfies: mirrorSelfies, stabilize: videoStabilization)
        if mode == .video {
            zoom.stop()
            isSwitching = true
            clearManualState()
            engine.changeMode(.video, audioAllowed: microphoneAllowed, stabilize: videoStabilization)
        }
    }

    func shutter() {
        if stackStarted != nil { engine.cancelStack(); return }
        if countdown != nil { cancelCountdown(); return }
        guard canCapture else { return }
        if mode == .video {
            isRecordingTransition = true
            if isRecording { engine.stopRecording() }
            else { beginBackgroundWork(); engine.startRecording() }
            return
        }
        if timerSeconds > 0 {
            let delay = timerSeconds
            countdown = delay
            countdownTask = Task { [weak self] in
                guard let self else { return }
                do {
                    for remaining in stride(from: delay, through: 1, by: -1) {
                        try Task.checkCancellation()
                        countdown = remaining
                        try await Task.sleep(for: .seconds(1))
                    }
                    countdown = nil
                    countdownTask = nil
                    if inForeground, canCapture { capturePhotoNow() }
                } catch { countdown = nil }
            }
        } else { capturePhotoNow() }
    }

    private func capturePhotoNow() {
        zoom.stop()
        isCapturing = true
        shutterGrade = photoGrade
        if nightSeconds == 0 {
            showCaptureFlash = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task { try? await Task.sleep(for: .milliseconds(85)); showCaptureFlash = false }
        }
        engine.takePhoto(flash: flash)
    }

    func focus(at point: CGPoint, locked: Bool) {
        guard isRunning, !isCapturing, countdown == nil else { return }
        focusLocked = locked
        engine.focus(at: point, locked: locked)
        if locked { showToast(manualExposure ? "对焦已锁定 · 保持手动曝光" : "自动曝光 / 对焦已锁定") }
    }

    func setEV(_ value: Double) {
        guard !manualExposure else { return }
        ev = CameraMath.clamp(value, lower: capabilities.minEV, upper: capabilities.maxEV)
        engine.setExposureBias(ev)
    }

    func enableManualExposure() {
        guard capabilities.canUseManualExposure, !manualExposure else { return }
        manualISO = CameraMath.clamp(metering.iso, lower: capabilities.minISO, upper: capabilities.maxISO)
        manualShutter = CameraMath.clamp(metering.shutter, lower: capabilities.minShutter, upper: capabilities.maxShutter)
        manualExposure = true
        ev = 0
        engine.setManualExposure(iso: manualISO, seconds: manualShutter)
    }

    func setISO(_ value: Double) {
        enableManualExposure()
        manualISO = CameraMath.clamp(value, lower: capabilities.minISO, upper: capabilities.maxISO)
        engine.setManualExposure(iso: manualISO, seconds: manualShutter)
    }

    func setShutter(progress: Double) {
        enableManualExposure()
        manualShutter = CameraMath.logarithmicValue(progress, minimum: capabilities.minShutter, maximum: capabilities.maxShutter)
        engine.setManualExposure(iso: manualISO, seconds: manualShutter)
    }

    func setWhiteBalance(_ kelvin: Double) {
        guard capabilities.canUseManualWhiteBalance else { return }
        manualWhiteBalance = true
        whiteBalance = kelvin
        engine.setWhiteBalance(kelvin: kelvin)
    }

    func automaticSelectedControl() {
        if selectedControl == .whiteBalance {
            manualWhiteBalance = false
            engine.setWhiteBalance(kelvin: nil)
        } else {
            manualExposure = false
            focusLocked = false
            ev = 0
            engine.setAutoExposure()
        }
    }

    func resetControls() {
        clearManualState()
        engine.resetControls()
        showToast("已恢复自动曝光、白平衡和对焦")
    }

    private func clearManualState() {
        selectedControl = nil
        manualExposure = false
        manualWhiteBalance = false
        focusLocked = false
        ev = 0
    }

    func export(_ item: CaptureItem, reportFailure: Bool = true) async {
        guard !item.exportedToPhotos, !exportingIDs.contains(item.id) else { return }
        exportingIDs.insert(item.id)
        defer { exportingIDs.remove(item.id) }
        do {
            try await PhotoLibraryWriter.save(item)
            // An index failure must not invite exporting a second copy to Photos.
            var updated = item
            updated.exportedToPhotos = true
            if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = updated }
            _ = try? await store.markExported(updated)
            showToast("已保存到系统照片")
        } catch {
            if reportFailure { alert = CameraAlert(title: "作品已保存在 App 内", message: error.localizedDescription) }
            else { showToast("已保存在作品中，可随时分享或导出") }
        }
    }

    func delete(_ item: CaptureItem) async {
        guard !exportingIDs.contains(item.id) else { return }
        do {
            try await store.delete(item)
            items.removeAll { $0.id == item.id }
        } catch { alert = CameraAlert(title: "删除失败", message: error.localizedDescription) }
    }

    func showToast(_ message: String) {
        toastTask?.cancel()
        toast = message
        toastTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)); self?.toast = nil }
            catch { /* Superseded by a newer toast. */ }
        }
    }

    private func handle(_ event: CameraEvent) {
        switch event {
        case .running(let running):
            isRunning = running
            isPreparing = false
            if !running, inForeground, statusMessage == nil { statusMessage = "相机暂未就绪，请重新连接。" }
        case .device(let device, let capabilities):
            zoom.configure(deviceID: capabilities.deviceID, scale: capabilities.zoomScale, current: capabilities.currentZoom)
            self.capabilities = capabilities
            mode = capabilities.mode
            activeDevice = device
            isSwitching = false
        case .metering(let values):
            metering = values
            if !values.ramping { zoom.synchronize(values.zoom) }
        case .nightStarted(let start, let seconds):
            captureSeconds = seconds
            stackStarted = start
        case .stackCancelled:
            shutterGrade = nil
            stackStarted = nil
            isCapturing = false
        case .photo(let result):
            let selected = shutterGrade
            shutterGrade = nil
            stackStarted = nil
            Task {
                switch result {
                case .success(let photo):
                    do { try await savePhoto(photo, applying: selected) }
                    catch { saveFailure(error) }
                case .failure(let error): saveFailure(error)
                }
                isCapturing = false
            }
        case .recordingStarted(let date):
            isRecording = true
            isRecordingTransition = false
            recordingStartedAt = date
        case .movie(let result):
            isRecording = false
            isRecordingTransition = true
            recordingStartedAt = nil
            Task {
                switch result {
                case .success(let url):
                    do { await finishSaving(try await store.store(movie: url)) }
                    catch {
                        // The original .mov is retained in tmp for recovery, rather than discarded.
                        saveFailure(error)
                    }
                case .failure(let error): saveFailure(error)
                }
                isRecordingTransition = false
                endBackgroundWork()
            }
        case .interrupted(let message):
            zoom.stop()
            statusMessage = message
            cancelCountdown()
        case .configurationFailed(let message):
            isPreparing = false
            isSwitching = false
            statusMessage = message
        case .controlFailed(let message):
            isSwitching = false
            alert = CameraAlert(title: "无法完成调节", message: message)
        }
    }

    private func finishSaving(_ item: CaptureItem) async {
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
        else { items.insert(item, at: 0) }
        if autoSaveToPhotos { await export(item, reportFailure: false) }
        else { showToast("已保存在作品中") }
    }

    private func saveFailure(_ error: Error) { alert = CameraAlert(title: "拍摄或保存失败", message: error.localizedDescription) }

    private func beginBackgroundWork() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "FinishCameraRecording") { [weak self] in
            Task { @MainActor [weak self] in self?.engine.stopRecording(); self?.endBackgroundWork() }
        }
    }

    private func endBackgroundWork() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
