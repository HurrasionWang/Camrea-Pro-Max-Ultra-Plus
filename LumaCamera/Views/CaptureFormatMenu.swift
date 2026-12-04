import SwiftUI

struct CaptureFormatMenu: View {
    @ObservedObject var model: CameraModel
    private var caps: CameraCapabilities { model.capabilities }

    var body: some View {
        Menu {
            if model.mode == .video {
                Section("画幅与帧率") {
                    ForEach(caps.videoOptions) { spec in
                        Button { model.chooseVideo(spec) } label: { choice(spec.title, spec == caps.videoSpec) }
                    }
                }
                Section("视频编码") {
                    ForEach(caps.codecs, id: \.self) { name in
                        Button { model.chooseVideo(caps.videoSpec, codec: name) } label: { choice(name, name == caps.codec) }
                    }
                }
            } else {
                Section("照片格式") {
                    ForEach(caps.encodings, id: \.self) { encoding in
                        Button {
                            model.longSeconds = 0
                            model.choosePhoto(encoding, size: nil)
                        } label: { choice(encoding == .raw ? "RAW（DNG）" : encoding.rawValue, model.longSeconds == 0 && caps.encoding == encoding) }
                    }
                }
                if model.longSeconds == 0 {
                    Section("照片像素") {
                        ForEach(caps.sizes) { size in
                            Button { model.choosePhoto(caps.encoding, size: size) } label: {
                                choice("\(size.label) · \(size.width) × \(size.height)", size == caps.size)
                            }
                        }
                    }
                }
                Section("防抖长曝光 · 合成 JPEG") {
                    ForEach([0, 1, 3, 10, 15, 30], id: \.self) { seconds in
                        Button { model.longSeconds = seconds } label: {
                            choice(seconds == 0 ? "关闭" : "\(seconds) 秒", model.longSeconds == seconds)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(model.mode == .photo && model.longSeconds > 0 ? "JPEG · \(model.longSeconds)s" : caps.formatLabel)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.lumaAccent)
            .padding(.horizontal, 12).frame(minHeight: 36)
            .background(.black.opacity(0.68), in: Capsule())
            .overlay { Capsule().strokeBorder(Color.lumaAccent.opacity(0.45), lineWidth: 0.75) }
        }
        .disabled(model.controlsLocked || !model.isRunning)
        .accessibilityLabel("拍摄规格与长曝光")
    }

    @ViewBuilder private func choice(_ title: String, _ selected: Bool) -> some View {
        if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}
