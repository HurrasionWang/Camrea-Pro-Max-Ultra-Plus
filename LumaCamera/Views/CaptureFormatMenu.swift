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
                            model.choosePhoto(encoding, size: nil)
                        } label: { choice(encoding == .raw ? "RAW（DNG）" : encoding.rawValue, caps.encoding == encoding) }
                    }
                }
                if !caps.sizes.isEmpty {
                    Section("照片像素") {
                        ForEach(caps.sizes) { size in
                            Button { model.choosePhoto(caps.encoding, size: size) } label: {
                                choice("\(size.label) · \(size.width) × \(size.height)", size == caps.size)
                            }
                        }
                    }
                }
            }
            if caps.lenses.count > 1 {
                Menu("镜头选择") {
                    ForEach(caps.lenses) { lens in
                        Button { model.selectLens(lens) } label: { choice(lens.title, lens.id == caps.deviceID) }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(label).lineLimit(1).minimumScaleFactor(0.72)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.lumaAccent)
            .padding(.horizontal, 10).frame(minHeight: 38)
            .background(.black.opacity(0.68), in: Capsule())
            .overlay { Capsule().strokeBorder(Color.lumaAccent.opacity(0.45), lineWidth: 0.75) }
        }
        .disabled(model.controlsLocked || !model.isRunning)
        .frame(minHeight: 44)
        .accessibilityLabel("拍摄规格与镜头，\(label)")
    }

    private var label: String {
        guard model.nightSeconds > 0, let size = caps.size else { return caps.formatLabel }
        let longEdge = min(3072, Int(max(size.width, size.height)))
        return "\(caps.encoding.rawValue) · \(longEdge) px"
    }

    @ViewBuilder private func choice(_ title: String, _ selected: Bool) -> some View {
        if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}
