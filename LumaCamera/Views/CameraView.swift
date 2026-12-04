import SwiftUI
import UIKit

struct CameraView: View {
    @ObservedObject var model: CameraModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var showSettings = false
    @State private var showGallery = false

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 720
            VStack(spacing: compact ? 10 : 16) {
                header
                quickControls
                viewfinder
                    .aspectRatio(model.mode == .photo ? 3.0 / 4 : 9.0 / 16, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: .infinity)
                    .layoutPriority(1)
                if model.showPro { ProControlsView(model: model) }
                modeSelector
                captureControls

            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(LinearGradient(colors: [Color(red: 0.12, green: 0.11, blue: 0.09), Color.lumaBackground, .black], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea())
        .task { await model.activate() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.activate() } }
            if phase == .background { model.suspend() }
            if phase == .inactive { model.cancelCountdown() }
        }
        .sheet(isPresented: $showSettings) { SettingsView(model: model) }
        .sheet(isPresented: $showGallery) { GalleryView(model: model) }
        .alert(item: Binding(get: { showGallery || showSettings ? nil : model.alert }, set: { model.alert = $0 })) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("知道了")))
        }
        .overlay(alignment: .top) {
            if let toast = model.toast {
                Text(toast)
                    .font(.system(size: 13, weight: .medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .glassEffect(.regular, in: Capsule())
                    .padding(.top, 80).padding(.horizontal, 20)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.showPro)
        .animation(.easeInOut(duration: 0.2), value: model.toast)
    }

    private var header: some View {
        HStack(alignment: .center) {
            HStack(spacing: 9) {
                Image(systemName: "camera.aperture")
                    .font(.system(size: 25, weight: .light)).foregroundStyle(Color.lumaAccent)
                    .frame(width: 41, height: 41)
                    .overlay { Circle().strokeBorder(Color.lumaAccent.opacity(0.38), lineWidth: 0.75) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(AppIdentity.name)
                        .font(.system(size: 18, weight: .medium, design: .serif))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 220, alignment: .leading)
                    Text(AppIdentity.developer.uppercased()).tracking(1.5)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.lumaAccent.opacity(0.85))
                }
            }
            Spacer()
            Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44) }
                .glassEffect(.regular.interactive(), in: Circle())
                .disabled(model.controlsLocked)
                .accessibilityLabel("相机设置")
        }
        .foregroundStyle(.white)
    }

    private var quickControls: some View {
        HStack {
            Menu {
                Picker("闪光灯", selection: $model.flash) {
                    ForEach(FlashChoice.allCases) { choice in Label(choice.title, systemImage: choice.symbol).tag(choice) }
                }
            } label: {
                Image(systemName: model.flash.symbol).frame(width: 44, height: 36)
                    .foregroundStyle(model.flash == .off ? .white.opacity(0.65) : Color.lumaAccent)
            }
            .disabled(model.controlsLocked || model.mode == .video || !model.capabilities.hasFlash || model.longSeconds > 0 || model.capabilities.encoding == .raw)
            .accessibilityLabel("闪光灯，\(model.flash.title)")

            Menu {
                Picker("定时拍摄", selection: $model.timerSeconds) {
                    Text("关闭").tag(0); Text("3 秒").tag(3); Text("10 秒").tag(10)
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                    if model.timerSeconds > 0 { Text("\(model.timerSeconds)s").font(.system(size: 11, design: .monospaced)) }
                }.frame(minWidth: 44, minHeight: 36)
            }
            .disabled(model.controlsLocked || model.mode == .video)
            .foregroundStyle(model.timerSeconds > 0 ? Color.lumaAccent : .white.opacity(0.65))
            .accessibilityLabel("定时拍摄，\(model.timerSeconds) 秒")

            Button { model.gridEnabled.toggle() } label: { Image(systemName: "grid").frame(width: 44, height: 36) }
                .foregroundStyle(model.gridEnabled ? Color.lumaAccent : .white.opacity(0.65))
                .accessibilityLabel(model.gridEnabled ? "关闭九宫格" : "开启九宫格")
            Spacer()
            Button { model.showPro.toggle(); if !model.showPro { model.selectedControl = nil } } label: {
                Text("PRO").font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .tracking(1).padding(.horizontal, 14).frame(height: 32)
                    .background(model.showPro ? Color.lumaAccent : .white.opacity(0.08), in: Capsule())
                    .foregroundStyle(model.showPro ? Color.black : .white.opacity(0.7))
            }.accessibilityLabel(model.showPro ? "收起专业调节" : "展开专业调节")
        }
        .font(.system(size: 16))
    }

    private var viewfinder: some View {
        ZStack {
            Color.black
            CameraPreview(engine: model.engine, device: model.activeDevice, zoom: model.metering.zoom,
                          enabled: model.isRunning && !model.isCapturing && !model.isSwitching && model.countdown == nil,
                          focus: model.focus, setZoom: model.setZoom)
            if model.gridEnabled, model.isRunning { GridOverlay().allowsHitTesting(false) }
            VStack {
                HStack(alignment: .top) {
                    if model.isRecording, let start = model.recordingStartedAt {
                        TimelineView(.periodic(from: .now, by: 0.5)) { context in
                            HStack(spacing: 6) {
                                Circle().fill(.red).frame(width: 6, height: 6)
                                Text(CameraMath.durationLabel(context.date.timeIntervalSince(start)))
                            }
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .padding(9).background(.black.opacity(0.45), in: Capsule())
                        }
                    } else {
                        HStack(spacing: 5) {
                            Circle().fill(model.isRunning ? Color.lumaAccent : .gray).frame(width: 5, height: 5)
                            Text(model.manualExposure ? "MANUAL" : "AUTO")
                        }
                        .font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(1.5)
                        .padding(9).background(.black.opacity(0.35), in: Capsule())
                    }
                    Spacer()
                    CaptureFormatMenu(model: model)
                }
                Spacer()
                if model.focusLocked {
                    Text(model.manualExposure ? "AF LOCK" : "AE / AF LOCK")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1)
                        .foregroundStyle(Color.lumaAccent)
                }
                if model.mode == .video, !model.capabilities.hasAudio {
                    Label("无声录像", systemImage: "mic.slash").font(.system(size: 11)).padding(6).background(.black.opacity(0.5), in: Capsule())
                }
                if let start = model.stackStarted {
                    TimelineView(.periodic(from: start, by: 0.2)) { clock in
                        let elapsed = max(0, clock.date.timeIntervalSince(start))
                        VStack(spacing: 6) {
                            Text("保持稳定 · 剩余 \(max(0, model.longSeconds - Int(elapsed))) 秒")
                            ProgressView(value: min(1, elapsed / Double(max(1, model.longSeconds))))
                            Text("已选 \(model.stackFrames) 帧 · 点快门取消")
                        }
                        .font(.caption.monospacedDigit()).padding(12).frame(maxWidth: 220)
                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                lensSelector
            }.padding(14)
            if model.showCaptureFlash { Color.white.opacity(0.65).allowsHitTesting(false) }
            if let count = model.countdown {
                VStack(spacing: 12) {
                    Text("\(count)").font(.system(size: 80, weight: .thin, design: .rounded))
                    Text("轻点快门取消").font(.system(size: 12))
                }
                .shadow(radius: 20).allowsHitTesting(false)
            }
            if model.isPreparing || model.isSwitching {
                ProgressView().tint(.white).padding(18).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
            }
            if let message = model.statusMessage {
                VStack(spacing: 16) {
                    Image(systemName: model.cameraDenied ? "camera.fill" : "camera.badge.ellipsis").font(.system(size: 32, weight: .light))
                    Text(message).font(.system(size: 14)).multilineTextAlignment(.center)
                    Button(model.cameraDenied ? "前往系统设置" : "重新连接") {
                        if model.cameraDenied, let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        else { Task { await model.activate() } }
                    }.buttonStyle(.borderedProminent).tint(.lumaAccent).foregroundStyle(.black)
                }
                .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black.opacity(0.78))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.08), lineWidth: 1).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
    }

    private var lensSelector: some View {
        HStack(spacing: 4) {
            ForEach(model.capabilities.lenses) { lens in
                Button { model.selectLens(lens) } label: {
                    Text(lens.title).font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 12).frame(height: 34)
                        .background(lens.id == model.capabilities.deviceID ? .white.opacity(0.16) : .clear, in: Capsule())
                        .foregroundStyle(lens.id == model.capabilities.deviceID ? Color.lumaAccent : .white)
                }.disabled(model.controlsLocked)
            }
            if model.capabilities.maxZoom > 1.01 {
                Menu {
                    ForEach([1.0, 1.5, 2, 3, 5, 8, 10, 15, 25].filter { $0 <= model.capabilities.maxZoom }, id: \.self) { factor in
                        Button(String(format: "%g×", factor)) { model.setZoom(factor) }
                    }
                } label: {
                    Text(String(format: "%.1f×", model.metering.zoom))
                        .monospacedDigit().font(.caption.bold()).foregroundStyle(Color.lumaAccent)
                        .padding(.horizontal, 8).frame(minHeight: 34)
                }.disabled(model.isCapturing || model.isSwitching || model.countdown != nil)
                .accessibilityLabel("镜头内变焦")
            }
        }
        .padding(4).background(.black.opacity(0.5), in: Capsule())
        .opacity(model.isRunning ? 1 : 0)
    }

    private var modeSelector: some View {
        HStack(spacing: 34) {
            ForEach(CaptureMode.allCases) { mode in
                Button { model.changeMode(mode) } label: {
                    VStack(spacing: 6) {
                        Text(mode.title).font(.system(size: 13, weight: .medium)).tracking(3)
                        Circle().fill(model.mode == mode ? Color.lumaAccent : .clear).frame(width: 4, height: 4)
                    }.frame(minWidth: 44, minHeight: 38)
                }
                .foregroundStyle(model.mode == mode ? Color.lumaAccent : .white.opacity(0.45))
                .disabled(model.controlsLocked || !model.isRunning)
                .accessibilityAddTraits(model.mode == mode ? .isSelected : [])
            }
        }
    }

    private var captureControls: some View {
        HStack {
            Button { showGallery = true } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 15).fill(.white.opacity(0.07))
                    if let item = model.items.first {
                        MediaThumbnail(item: item).clipShape(RoundedRectangle(cornerRadius: 15))
                    } else { Image(systemName: "photo.on.rectangle.angled").font(.system(size: 20)).foregroundStyle(.white.opacity(0.6)) }
                }.frame(width: 50, height: 50)
                    .overlay { RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.16), lineWidth: 1) }
            }.disabled(model.isCapturing || model.isRecording || model.isRecordingTransition)
                .accessibilityLabel("查看拍摄作品")
            Spacer()
            Button { model.shutter() } label: {
                ZStack {
                    Circle().stroke(model.mode == .video ? .white.opacity(0.6) : Color.lumaAccent, lineWidth: 2)
                    if model.stackStarted != nil {
                        Image(systemName: "xmark").foregroundStyle(Color.lumaAccent)
                    } else if model.isCapturing || model.isRecordingTransition {
                        ProgressView().tint(.white)
                    } else if model.isRecording {
                        RoundedRectangle(cornerRadius: 5).fill(.red).frame(width: 28, height: 28)
                    } else {
                        if model.mode == .video {
                            Circle().fill(.red).padding(7)
                        } else {
                            Circle().fill(LinearGradient(colors: [Color(red: 1, green: 0.93, blue: 0.75), Color.lumaAccent, Color(red: 0.61, green: 0.45, blue: 0.24)], startPoint: .topLeading, endPoint: .bottomTrailing)).padding(7)
                        }
                    }
                }.frame(width: 76, height: 76)
            }
            .buttonStyle(.plain)
            .disabled(!model.canCapture && model.countdown == nil && model.stackStarted == nil)
            .opacity(model.isRunning ? 1 : 0.4)
            .accessibilityLabel(model.stackStarted != nil ? "取消长曝光" : model.countdown != nil ? "取消定时拍摄" : model.mode == .photo ? "拍照" : model.isRecording ? "停止录像" : "开始录像")
            Spacer()
            Button { model.flipCamera() } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.system(size: 23, weight: .light)).frame(width: 50, height: 50)
                    .glassEffect(.regular.interactive(), in: Circle())
            }.disabled(model.controlsLocked || !model.isRunning).accessibilityLabel("切换前后摄像头")
        }.foregroundStyle(.white)
    }
}

private struct GridOverlay: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                for fraction in [CGFloat(1) / 3, CGFloat(2) / 3] {
                    let x = proxy.size.width * fraction
                    let y = proxy.size.height * fraction
                    path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: proxy.size.height))
                    path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                }
            }.stroke(.white.opacity(0.24), lineWidth: 0.5)
        }
    }
}
