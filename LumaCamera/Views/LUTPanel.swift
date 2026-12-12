import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct LUTPanel: View {
    @ObservedObject var model: CameraModel
    /// A gallery edit has its own selection. Only the camera panel changes future captures.
    let item: CaptureItem?
    @Environment(\.dismiss) private var dismiss
    @State private var names: [String] = []
    @State private var selected: LUTGrade?
    @State private var strength = 1.0
    @State private var source: UIImage?
    @State private var output: UIImage?
    @State private var showOriginal = false
    @State private var picking = false
    @State private var loading = true
    @State private var exportTask: Task<Void, Never>?
    @State private var error: CameraAlert?
    @State private var saved = false
    @State private var revision = 0

    private var busy: Bool { loading || exportTask != nil }
    private var grade: LUTGrade? {
        guard let selected else { return nil }
        return LUTGrade(name: selected.name, cube: selected.cube, strength: strength)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    preview
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.black)
                    if let selected {
                        VStack(spacing: 8) {
                            HStack {
                                Text(displayName(selected.name)).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text("\(Int((strength * 100).rounded()))%")
                                    .foregroundStyle(Color.lumaAccent).monospacedDigit()
                            }.font(.subheadline.weight(.medium))
                            Slider(value: $strength, in: 0...1, step: 0.01)
                                .accessibilityLabel("调色强度")
                                .onChange(of: strength) { _, _ in revision += 1 }
                        }.padding(.vertical, 5)
                    }
                } footer: { Text(note) }
                Section {
                    Button { picking = true } label: {
                        Label("从「文件」导入 LUT", systemImage: "square.and.arrow.down")
                            .frame(minHeight: 36)
                    }
                    option(nil)
                    ForEach(names, id: \.self) { name in
                        option(name)
                            .swipeActions(allowsFullSwipe: false) {
                                Button("移除", role: .destructive) {
                                    run {
                                        try await model.lutFiles.remove(name)
                                        if model.grade?.name == name { model.setGrade(nil) }
                                        if selected?.name == name { setSelection(nil) }
                                        names.removeAll { $0 == name }
                                    }
                                }
                            }
                    }
                } header: { Text("我的 LUT") } footer: {
                    Text("支持 .cube 格式的 3D LUT（2–65 阶，最多 24 MB）。建议选择适用于标准 sRGB 画面的文件。左滑可移除本机副本。")
                }
            }
            .disabled(busy)
            .safeAreaInset(edge: .bottom) {
                if let item {
                    Button {
                        if let task = exportTask { task.cancel(); return }
                        guard let grade else { return }
                        exportTask = Task {
                            defer { exportTask = nil }
                            do {
                                try await model.saveGradedCopy(item, grade: grade)
                                saved = true
                            } catch {
                                if !Task.isCancelled { report(error) }
                            }
                        }
                    } label: {
                        HStack {
                            if exportTask != nil { ProgressView().tint(.black) }
                            Text(exportTask == nil ? "保存调色副本" : "正在处理 · 取消")
                        }
                        .fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .buttonStyle(.borderedProminent).tint(.lumaAccent).foregroundStyle(.black)
                    .disabled(loading || grade == nil || strength <= 0)
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .background(.ultraThinMaterial)
                }
            }
            .navigationTitle(item == nil ? "LUT 调色" : "作品调色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if loading { ProgressView() }
                    else if item == nil {
                        Button("完成") {
                            model.setGrade(grade)
                            dismiss()
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .task {
            defer { loading = false }
            do { names = try await model.lutFiles.names() } catch { report(error) }
            if let sample = item ?? model.items.first {
                source = await ThumbnailLoader.shared.image(for: sample, pixels: 920)
            }
            if source == nil, item == nil { source = colorChart() }
            setSelection(model.grade)
        }
        .task(id: revision) {
            guard let source, let grade, grade.strength > 0 else { output = nil; return }
            do {
                try await Task.sleep(for: .milliseconds(35))
                let result = try await LUTRenderer.shared.preview(source, grade: grade)
                try Task.checkCancellation()
                output = result
            } catch {
                if !Task.isCancelled { output = nil; report(error) }
            }
        }
        // Some providers publish an unregistered .cube as generic data. Validate extension and bytes after picking.
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                run {
                    let imported = try await model.lutFiles.add(url)
                    names = try await model.lutFiles.names()
                    setSelection(LUTGrade(name: imported.name, cube: imported.cube, strength: 1))
                }
            case .failure(let failure): report(failure)
            }
        }
        .alert(item: $error) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("知道了")))
        }
        .alert("调色副本已保存", isPresented: $saved) {
            Button("完成") { dismiss() }
        } message: { Text("返回「作品」即可查看，原文件已保留。") }
    }

    private var note: String {
        if item?.kind == .video {
            return "预览使用视频首帧。保存时重新编码为 MOV，编码和帧率可能变化。原始视频会保留。"
        }
        if item != nil { return "另存调色副本，原照片和拍摄设置保持不变。" }
        if model.mode == .video {
            return "录像保留原色。录完进入「作品」，打开视频后点 LUT 可另存调色副本。"
        }
        if model.capabilities.encoding == .raw { return "RAW 保留原色。切换到 JPEG 或 HEIF 后，新照片会应用所选 LUT。" }
        return "预览使用最近的作品或色卡。点「完成」后，新拍的 JPEG 和 HEIF 会保存调色效果。取景器保持原色。"
    }

    private var preview: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.black
            if let source {
                Image(uiImage: showOriginal ? source : (output ?? source))
                    .resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                if selected != nil {
                    Button { showOriginal.toggle() } label: {
                        Label(showOriginal ? "原色" : "调色", systemImage: "circle.lefthalf.filled")
                            .font(.caption.bold()).padding(.horizontal, 12).frame(minHeight: 36)
                            .background(.black.opacity(0.7), in: Capsule()).foregroundStyle(.white)
                    }
                    .buttonStyle(.plain).padding(8)
                    .accessibilityLabel("切换原色与调色预览")
                }
            } else if loading { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else { Text("此作品无法预览").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.frame(height: 225)
    }

    private func displayName(_ name: String) -> String { (name as NSString).deletingPathExtension }

    private func option(_ name: String?) -> some View {
        let active = selected?.name == name
        return Button {
            guard let name else { setSelection(nil); return }
            guard !active else { return }
            run {
                let cube = try await model.lutFiles.load(name)
                setSelection(LUTGrade(name: name, cube: cube, strength: strength > 0 ? strength : 1))
            }
        } label: {
            HStack {
                Text(name.map(displayName) ?? "原色").lineLimit(2).truncationMode(.middle)
                Spacer()
                if active { Image(systemName: "checkmark").fontWeight(.semibold) }
            }
            .foregroundStyle(active ? Color.lumaAccent : Color.primary)
            .frame(minHeight: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func setSelection(_ value: LUTGrade?) {
        selected = value
        strength = value?.strength ?? 1
        output = nil
        showOriginal = false
        revision += 1
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        loading = true
        Task {
            defer { loading = false }
            do { try await operation() } catch { report(error) }
        }
    }

    private func report(_ failure: Error) {
        error = CameraAlert(title: "无法完成 LUT 操作", message: failure.localizedDescription)
    }

    // A neutral ramp, skin tones and saturated patches give first-time users a comparison without Photos access.
    private func colorChart() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 720, height: 420), format: format).image { ctx in
            for row in 0..<5 {
                for col in 0..<12 {
                    let position = CGFloat(col) / 11
                    let color: UIColor
                    if row == 4 { color = UIColor(white: position, alpha: 1) }
                    else if row == 3 { color = UIColor(hue: 0.065, saturation: 0.64 - position * 0.46, brightness: 0.23 + position * 0.75, alpha: 1) }
                    else { color = UIColor(hue: CGFloat(col) / 12, saturation: row == 0 ? 0.36 : 0.84, brightness: row == 2 ? 0.6 : 0.97, alpha: 1) }
                    color.setFill()
                    ctx.fill(CGRect(x: col * 60, y: row * 84, width: 60, height: 84))
                }
            }
        }
    }
}
