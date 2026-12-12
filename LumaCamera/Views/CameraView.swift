import SwiftUI
import UIKit

struct CameraView: View {
    @ObservedObject var model: CameraModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var showSettings = false
    @State private var showGallery = false
    @State private var showFormats = false
    @State private var showLUT = false

    var body: some View {
        ZStack {
            viewfinder.ignoresSafeArea()
            VStack(spacing: 8) {
                toolbar
                cameraStatus
                Spacer(minLength: 4)
                if model.showPro, !model.isCapturing, !model.isRecording {
                    ProControlsView(model: model)
                        .padding(10)
                        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 22))
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if model.zoomEnabled {
                    ZoomDial(zoom: model.zoom, scale: model.capabilities.zoomScale)
                        .id(model.capabilities.deviceID)
                } else if let start = model.stackStarted {
                    nightProgress(start)
                } else {
                    Color.clear.frame(height: 48).allowsHitTesting(false)
                }
                modeSelector
                captureControls
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 12)
            captureStatus
            if let message = model.statusMessage { errorOverlay(message) }
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden(true)
        .task { await model.activate() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.activate() } }
            if phase == .background { model.suspend() }
            if phase == .inactive { model.cancelCountdown(); model.zoom.stop() }
        }
        .onChange(of: model.stackStarted != nil) { _, capturing in
            UIApplication.shared.isIdleTimerDisabled = capturing
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .sheet(isPresented: $showFormats) { CaptureFormatSheet(model: model) }
        .sheet(isPresented: $showLUT) { LUTPanel(model: model, item: nil) }
        .sheet(isPresented: $showSettings) { SettingsView(model: model) }
        .sheet(isPresented: $showGallery) { GalleryView(model: model) }
        .alert(item: Binding(get: { showGallery || showSettings || showFormats || showLUT ? nil : model.alert }, set: { model.alert = $0 })) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("知道了")))
        }
        .animation(.easeInOut(duration: 0.2), value: model.showPro)
    }

    private var viewfinder: some View {
        ZStack {
            CameraPreview(engine: model.engine, device: model.activeDevice, zoom: model.zoom,
                          enabled: model.isRunning && !model.isCapturing && !model.isSwitching && model.countdown == nil,
                          focus: model.focus)
            if model.gridEnabled, model.isRunning { GridOverlay().allowsHitTesting(false) }
            LinearGradient(stops: [
                .init(color: .black.opacity(0.60), location: 0),
                .init(color: .clear, location: 0.23),
                .init(color: .clear, location: 0.61),
                .init(color: .black.opacity(0.80), location: 1)
            ], startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
            if model.showCaptureFlash { Color.black.opacity(0.65).allowsHitTesting(false) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            if model.mode == .photo {
                Menu {
                    Picker("闪光灯", selection: $model.flash) {
                        ForEach(FlashChoice.allCases) { choice in
                            Label(choice.title, systemImage: choice.symbol).tag(choice)
                        }
                    }
                } label: {
                    Image(systemName: model.flash.symbol)
                        .foregroundStyle(model.flash == .off ? .white : Color.lumaAccent)
                        .frame(width: 44, height: 44).background(.black.opacity(0.44), in: Circle())
                }
                .accessibilityLabel("闪光灯，\(model.flash.title)")
                .disabled(!model.capabilities.hasFlash || model.capabilities.encoding == .raw)
            }
            Button {
                model.showPro.toggle()
                if !model.showPro { model.selectedControl = nil }
            } label: {
                Text("PRO").font(.system(size: 12, weight: .bold, design: .rounded)).tracking(0.6)
                    .frame(width: 51, height: 38)
                    .foregroundStyle(model.showPro ? Color.black : .white)
                    .background(model.showPro ? Color.lumaAccent : .black.opacity(0.44), in: Capsule())
                    .frame(height: 44)
            }.accessibilityLabel(model.showPro ? "收起专业调节" : "展开专业调节")
            Spacer(minLength: 0)
            Button { showLUT = true } label: {
                Image(systemName: "camera.filters")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(model.photoGrade == nil ? Color.white : Color.black)
                    .frame(width: 44, height: 44)
                    .background(model.photoGrade == nil ? Color.black.opacity(0.44) : Color.lumaAccent, in: Circle())
            }
            .disabled(model.loadingGrade)
            .accessibilityLabel("LUT 调色与导入")
            CaptureFormatMenu(model: model) { showFormats = true }
            Menu {
                if model.mode == .photo {
                    Picker("定时拍摄", selection: $model.timerSeconds) {
                        Text("不定时").tag(0)
                        Text("3 秒后拍摄").tag(3)
                        Text("10 秒后拍摄").tag(10)
                    }
                }
                Button { showLUT = true } label: { Label("LUT 调色与导入", systemImage: "camera.filters") }
                    .disabled(model.loadingGrade)
                Toggle(isOn: $model.gridEnabled) { Label("九宫格", systemImage: "grid") }
                Button { showSettings = true } label: { Label("相机设置", systemImage: "gearshape") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44).background(.black.opacity(0.44), in: Circle())
            }
            .accessibilityLabel("更多拍摄选项")
        }
        .disabled(model.controlsLocked)
    }

    private var cameraStatus: some View {
        HStack(spacing: 8) {
            if model.isRecording, let start = model.recordingStartedAt {
                TimelineView(.periodic(from: start, by: 0.5)) { clock in
                    Text(CameraMath.durationLabel(clock.date.timeIntervalSince(start)))
                        .monospacedDigit().padding(.horizontal, 12).frame(height: 30)
                        .background(.red, in: Capsule())
                }
            }
            if model.mode == .video, !model.capabilities.hasAudio {
                Label("无声", systemImage: "mic.slash.fill").statusPill()
            }
            if model.mode == .photo, model.timerSeconds > 0 {
                Label("\(model.timerSeconds)s", systemImage: "timer").statusPill()
            }
            if model.nightSeconds > 0 {
                Label("\(model.nightSeconds)s", systemImage: "moon.fill")
                    .foregroundStyle(Color.lumaAccent).statusPill()
                    .accessibilityLabel("自动夜景，预计 \(model.nightSeconds) 秒")
            }
            if model.focusLocked { Text(model.manualExposure ? "AF 锁定" : "AE/AF 锁定").statusPill() }
            if model.manualExposure { Text("M").statusPill() }
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .frame(height: 32)
        .allowsHitTesting(false)
    }

    private func nightProgress(_ start: Date) -> some View {
        TimelineView(.periodic(from: start, by: 0.1)) { clock in
            let elapsed = max(0, clock.date.timeIntervalSince(start))
            let seconds = max(1, model.captureSeconds)
            VStack(spacing: 7) {
                Text(elapsed < Double(seconds) ? "保持稳定  \(seconds - Int(elapsed)) 秒" : "正在合成")
                    .font(.system(size: 13, weight: .medium)).monospacedDigit()
                ProgressView(value: min(1, elapsed / Double(seconds))).tint(.lumaAccent)
            }
            .padding(.horizontal, 22).frame(width: 210, height: 48)
            .background(.black.opacity(0.62), in: Capsule())
        }
        .allowsHitTesting(false)
    }

    private var modeSelector: some View {
        HStack(spacing: 0) {
            ForEach(CaptureMode.allCases) { mode in
                Button { model.changeMode(mode) } label: {
                    Text(mode.title).font(.system(size: 14, weight: .semibold)).tracking(1.2)
                        .foregroundStyle(model.mode == mode ? Color.lumaAccent : .white.opacity(0.84))
                        .frame(width: 76, height: 36)
                        .background(model.mode == mode ? .white.opacity(0.13) : .clear, in: Capsule())
                        .frame(height: 44)
                }
                .disabled(model.controlsLocked || !model.isRunning)
                .accessibilityAddTraits(model.mode == mode ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .background(.black.opacity(0.36), in: Capsule())
    }

    private var captureControls: some View {
        HStack {
            Button { showGallery = true } label: {
                ZStack {
                    if let item = model.items.first {
                        MediaThumbnail(item: item)
                    } else {
                        Image(systemName: "photo.on.rectangle.angled").font(.system(size: 21))
                    }
                }
                .frame(width: 52, height: 52)
                .background(.black.opacity(0.48))
                .clipShape(RoundedRectangle(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.white.opacity(0.48), lineWidth: 1) }
            }
            .accessibilityLabel("查看作品")
            .disabled(model.controlsLocked)
            Spacer()
            Button { model.shutter() } label: {
                ZStack {
                    Circle().strokeBorder(.white, lineWidth: 3)
                    if model.stackStarted != nil || model.countdown != nil {
                        Image(systemName: "xmark").font(.title2.weight(.medium)).foregroundStyle(Color.lumaAccent)
                    } else if model.isCapturing || model.isRecordingTransition {
                        ProgressView().tint(.white)
                    } else if model.isRecording {
                        RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 30, height: 30)
                    } else if model.mode == .video {
                        Circle().fill(.red).padding(8)
                    } else {
                        Circle().fill(LinearGradient(colors: [Color(red: 1, green: 0.95, blue: 0.83),
                            .lumaAccent, Color(red: 0.75, green: 0.56, blue: 0.30)],
                            startPoint: .topLeading, endPoint: .bottomTrailing)).padding(8)
                    }
                }
                .frame(width: 82, height: 82)
                .background(.black.opacity(0.24), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!model.canCapture && model.countdown == nil && model.stackStarted == nil)
            .accessibilityLabel(shutterLabel)
            Spacer()
            Button { model.flipCamera() } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.system(size: 24, weight: .medium)).frame(width: 52, height: 52)
                    .background(.black.opacity(0.48), in: Circle())
            }
            .disabled(model.controlsLocked || !model.isRunning).accessibilityLabel("切换前后摄像头")
        }
        .padding(.horizontal, 14)
    }

    private var shutterLabel: String {
        if model.stackStarted != nil { return "取消夜景拍摄" }
        if model.countdown != nil { return "取消定时拍摄" }
        if model.mode == .photo { return "拍照" }
        return model.isRecording ? "停止录像" : "开始录像"
    }

    @ViewBuilder private var captureStatus: some View {
        if let count = model.countdown {
            Text("\(count)").font(.system(size: 88, weight: .light, design: .rounded))
                .shadow(radius: 15).allowsHitTesting(false)
        } else if model.isPreparing || model.isSwitching {
            ProgressView().tint(.white).padding(18).background(.black.opacity(0.5), in: Circle())
                .allowsHitTesting(false)
        } else if let toast = model.toast {
            VStack {
                Text(toast)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(.black.opacity(0.68), in: Capsule())
                    .padding(.top, 100)
                Spacer()
            }.allowsHitTesting(false)
        }
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill").font(.largeTitle)
            Text(message).multilineTextAlignment(.center)
            Button(model.cameraDenied ? "前往系统设置" : "重新连接") {
                if model.cameraDenied, let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                else { Task { await model.activate() } }
            }.buttonStyle(.borderedProminent).tint(.lumaAccent).foregroundStyle(.black)
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Color.black.opacity(0.84).ignoresSafeArea() }
    }
}

private extension View {
    func statusPill() -> some View {
        padding(.horizontal, 10).frame(height: 30).background(.black.opacity(0.53), in: Capsule())
    }
}

private struct GridOverlay: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                for fraction in [CGFloat(1) / 3, CGFloat(2) / 3] {
                    let x = proxy.size.width * fraction
                    let y = proxy.size.height * fraction
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: proxy.size.height))
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                }
            }.stroke(.white.opacity(0.3), lineWidth: 0.5)
        }
    }
}
