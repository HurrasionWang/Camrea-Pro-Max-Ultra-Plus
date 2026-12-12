@preconcurrency import AVFoundation
import AVKit
import ImageIO
import SwiftUI
import UIKit

actor ThumbnailLoader {
    static let shared = ThumbnailLoader()
    private let cache = NSCache<NSString, UIImage>()

    init() { cache.totalCostLimit = 32 * 1024 * 1024 }

    func image(for item: CaptureItem, pixels: Int) async -> UIImage? {
        let key = "\(item.filename)-\(pixels)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let image: UIImage?
        if item.kind == .photo {
            guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pixels]
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
        } else {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: item.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: CGFloat(pixels), height: CGFloat(pixels))
            if let frame = try? await generator.image(at: .zero) { image = UIImage(cgImage: frame.image) }
            else { image = nil }
        }
        if let image { cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4)) }
        return image
    }
}

struct MediaThumbnail: View {
    let item: CaptureItem
    @State private var thumbnail: UIImage?

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomTrailing) {
                Color.white.opacity(0.05)
                if let thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped()
                } else { Image(systemName: item.kind == .photo ? "photo" : "video").frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(.secondary) }
                if item.kind == .video { Image(systemName: "play.fill").font(.caption2).padding(7).shadow(radius: 3) }
            }
        }
        .task(id: item.id) { thumbnail = await ThumbnailLoader.shared.image(for: item, pixels: 420) }
    }
}

struct GalleryView: View {
    @ObservedObject var model: CameraModel
    @Environment(\.dismiss) private var dismiss
    private let columns = [GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3)]

    var body: some View {
        NavigationStack {
            Group {
                if model.items.isEmpty {
                    ContentUnavailableView("还没有作品", systemImage: "camera.aperture", description: Text("回到相机，记录你的第一束光。"))
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 3) {
                            ForEach(model.items) { item in
                                NavigationLink { MediaDetailView(model: model, itemID: item.id) } label: {
                                    MediaThumbnail(item: item).aspectRatio(0.8, contentMode: .fit).clipped()
                                }
                                .accessibilityLabel("\(item.kind == .photo ? "照片" : "视频")，\(item.createdAt.formatted())")
                            }
                        }.padding(.horizontal, 3)
                    }
                }
            }
            .navigationTitle("作品")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
        .alert(item: $model.alert) { alert in Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("知道了"))) }
    }
}

private struct MediaDetailView: View {
    @ObservedObject var model: CameraModel
    let itemID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var showDelete = false
    @State private var showShare = false
    @State private var showLUT = false
    @State private var failedLoading = false

    private var item: CaptureItem? { model.items.first { $0.id == itemID } }

    var body: some View {
        Group {
            if let item {
                VStack(spacing: 20) {
                    ZStack {
                        Color.black
                        if item.kind == .video {
                            if let player { VideoPlayer(player: player) }
                            else { ProgressView() }
                        } else if let image {
                            Image(uiImage: image).resizable().scaledToFit()
                        } else if failedLoading { ContentUnavailableView("预览暂不可用", systemImage: "photo", description: Text("原文件仍可通过下方分享按钮导出。")) }
                        else { ProgressView() }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(spacing: 5) {
                        Text(item.createdAt.formatted(date: .abbreviated, time: .standard)).font(.footnote)
                        Text(item.exportedToPhotos ? "已保存到系统照片" : "原文件保存在 App 内").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 22) {
                        if item.url.pathExtension.lowercased() != "dng" {
                            Button { player?.pause(); showLUT = true } label: {
                                Label("LUT", systemImage: "camera.filters")
                            }
                            .disabled(model.exportingIDs.contains(item.id))
                            .accessibilityLabel("LUT 调色并另存副本")
                        }
                        Button { player?.pause(); showShare = true } label: { Label("分享", systemImage: "square.and.arrow.up") }
                        Button { Task { await model.export(item) } } label: {
                            if model.exportingIDs.contains(item.id) { ProgressView() }
                            else { Label(item.exportedToPhotos ? "已保存" : "保存", systemImage: item.exportedToPhotos ? "checkmark.circle" : "square.and.arrow.down") }
                        }.disabled(item.exportedToPhotos || model.exportingIDs.contains(item.id))
                        Button(role: .destructive) { player?.pause(); showDelete = true } label: { Image(systemName: "trash") }
                            .disabled(model.exportingIDs.contains(item.id)).accessibilityLabel("删除 App 内原文件")
                    }
                    .font(.system(size: 14)).padding(.bottom, 20)
                }
                .task(id: item.id) {
                    if item.kind == .video { player = AVPlayer(url: item.url) }
                    else { image = await ThumbnailLoader.shared.image(for: item, pixels: 2560); failedLoading = image == nil }
                }
                .sheet(isPresented: $showLUT) { LUTPanel(model: model, item: item) }
                .sheet(isPresented: $showShare) { ActivitySheet(url: item.url) }
                .confirmationDialog("删除 App 内的原文件？系统照片中的副本会保留。", isPresented: $showDelete, titleVisibility: .visible) {
                    Button("删除原文件", role: .destructive) { Task { await model.delete(item); if self.item == nil { dismiss() } } }
                }
            } else { ContentUnavailableView("作品已删除", systemImage: "photo") }
        }
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { player?.pause() }
    }
}

private struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
