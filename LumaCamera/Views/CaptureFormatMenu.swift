import SwiftUI

struct CaptureFormatMenu: View {
    @ObservedObject var model: CameraModel
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 5) {
                Text(label).lineLimit(1).minimumScaleFactor(0.72)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.lumaAccent)
            .padding(.horizontal, 10).frame(minHeight: 38)
            .background(.black.opacity(0.68), in: Capsule())
            .overlay { Capsule().strokeBorder(Color.lumaAccent.opacity(0.45), lineWidth: 0.75) }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .disabled(model.controlsLocked || !model.isRunning)
        .accessibilityLabel("拍摄规格与镜头，\(label)")
    }

    private var label: String {
        guard model.nightSeconds > 0, let size = model.capabilities.size else { return model.capabilities.formatLabel }
        return "\(model.capabilities.encoding.rawValue) · \(min(3072, Int(max(size.width, size.height)))) px"
    }
}

struct CaptureFormatSheet: View {
    @ObservedObject var model: CameraModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CaptureFormatList(caps: model.capabilities, locked: model.controlsLocked || !model.isRunning) { selection in
                switch selection {
                case .photo(let encoding, let size): model.choosePhoto(encoding, size: size)
                case .video(let spec, let codec): model.chooseVideo(spec, codec: codec)
                case .lens(let lens): model.selectLens(lens)
                }
            }
            .navigationTitle(model.mode == .photo ? "照片规格" : "视频规格")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if model.isSwitching { ProgressView() }
                }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .presentationContentInteraction(.scrolls)
        .presentationDragIndicator(.visible)
        .alert(item: $model.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("知道了")))
        }
    }
}

enum FormatSelection {
    case photo(PhotoEncoding, PhotoSize?)
    case video(VideoSpec, String?)
    case lens(LensOption)
}

/// A single vertical scroll owner. Session reconfiguration only locks the row buttons.
struct CaptureFormatList: View {
    let caps: CameraCapabilities
    let locked: Bool
    let select: (FormatSelection) -> Void

    var body: some View {
        List {
            if caps.mode == .video {
                Section("分辨率与帧率") {
                    ForEach(caps.videoOptions) { spec in
                        row(spec.title, selected: spec == caps.videoSpec, action: .video(spec, nil))
                    }
                }
                Section("视频编码") {
                    ForEach(caps.codecs, id: \.self) { codec in
                        row(codec, selected: codec == caps.codec, action: .video(caps.videoSpec, codec))
                    }
                }
            } else {
                Section("照片格式") {
                    ForEach(caps.encodings, id: \.self) { encoding in
                        row(encoding == .raw ? "RAW（DNG）" : encoding.rawValue,
                            selected: caps.encoding == encoding, action: .photo(encoding, nil))
                    }
                }
                if !caps.sizes.isEmpty {
                    Section("照片分辨率") {
                        ForEach(caps.sizes) { size in
                            row(size.label, detail: "\(size.width) × \(size.height)",
                                selected: size == caps.size, action: .photo(caps.encoding, size))
                        }
                    }
                }
            }
            if caps.lenses.count > 1 {
                Section {
                    ForEach(caps.lenses) { lens in
                        row(lens.title, selected: lens.id == caps.deviceID, action: .lens(lens))
                    }
                } header: { Text("镜头选择") } footer: {
                    Text("切换镜头后，可选规格会随之更新。选择「自动切换」可在变焦时自动切换镜头。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollIndicators(.visible)
        .scrollBounceBehavior(.always, axes: .vertical)
        .accessibilityIdentifier("capture.formats")
    }

    private func row(_ title: String, detail: String? = nil, selected: Bool, action: FormatSelection) -> some View {
        Button {
            if !selected { select(action) }
        } label: {
            HStack(spacing: 12) {
                Text(title).fontWeight(selected ? .semibold : .regular)
                Spacer(minLength: 2)
                if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                Image(systemName: "checkmark").font(.body.bold()).opacity(selected ? 1 : 0)
            }
            .monospacedDigit()
            .foregroundStyle(selected ? Color.lumaAccent : Color.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(locked)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
