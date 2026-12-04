@preconcurrency import Photos
import Foundation

struct CaptureItem: Identifiable, Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case photo, video }
    let id: UUID
    let filename: String
    let createdAt: Date
    let kind: Kind
    var exportedToPhotos: Bool
    var url: URL { MediaStore.directory.appendingPathComponent(filename) }
}

/// Captures are durable inside the app before a Photos permission prompt is shown.
/// Rebuilding the list from disk also recovers media if an index write was interrupted.
actor MediaStore {
    nonisolated static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Captures", isDirectory: true)
    }
    private var index: [String: CaptureItem] = [:]
    private var loaded = false
    private var indexURL: URL { Self.directory.appendingPathComponent("index.json") }

    func load() throws -> [CaptureItem] {
        try ensureDirectory()
        if !loaded {
            if let data = try? Data(contentsOf: indexURL), let items = try? JSONDecoder().decode([CaptureItem].self, from: data) {
                index = Dictionary(items.map { ($0.filename, $0) }, uniquingKeysWith: { first, _ in first })
            }
            loaded = true
        }
        let urls = try FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])
        let media = urls.filter { ["heic", "jpg", "dng", "mov"].contains($0.pathExtension.lowercased()) }
        let names = Set(media.map(\.lastPathComponent))
        index = index.filter { names.contains($0.key) }
        for url in media where index[url.lastPathComponent] == nil {
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) ?? UUID()
            index[url.lastPathComponent] = CaptureItem(id: id, filename: url.lastPathComponent, createdAt: created, kind: url.pathExtension == "mov" ? .video : .photo, exportedToPhotos: false)
        }
        return sortedItems()
    }

    func store(photo: CapturedPhoto) throws -> CaptureItem {
        if !loaded { _ = try load() }
        let id = UUID()
        let filename = "\(id.uuidString).\(photo.fileExtension)"
        try photo.data.write(to: Self.directory.appendingPathComponent(filename), options: .atomic)
        let item = CaptureItem(id: id, filename: filename, createdAt: Date(), kind: .photo, exportedToPhotos: false)
        index[filename] = item
        // Media is already durable. Failure to update metadata must not discard the capture.
        try? persistIndex()
        return item
    }

    func store(movie url: URL) throws -> CaptureItem {
        if !loaded { _ = try load() }
        let id = UUID()
        let filename = "\(id.uuidString).mov"
        try FileManager.default.moveItem(at: url, to: Self.directory.appendingPathComponent(filename))
        let item = CaptureItem(id: id, filename: filename, createdAt: Date(), kind: .video, exportedToPhotos: false)
        index[filename] = item
        try? persistIndex()
        return item
    }

    func markExported(_ item: CaptureItem) throws -> CaptureItem {
        var updated = item
        updated.exportedToPhotos = true
        index[updated.filename] = updated
        try persistIndex()
        return updated
    }

    func delete(_ item: CaptureItem) throws {
        try FileManager.default.removeItem(at: item.url)
        index.removeValue(forKey: item.filename)
        try? persistIndex()
    }

    private func ensureDirectory() throws {
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    }
    private func persistIndex() throws {
        try JSONEncoder().encode(sortedItems()).write(to: indexURL, options: .atomic)
    }
    private func sortedItems() -> [CaptureItem] { index.values.sorted { $0.createdAt > $1.createdAt } }
}

enum PhotoLibraryError: LocalizedError {
    case denied
    var errorDescription: String? { "未获得添加照片的权限。作品已保存在 App 内，你可以分享导出，或在系统设置中允许添加照片。" }
}

enum PhotoLibraryWriter {
    static func save(_ item: CaptureItem) async throws {
        var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
        guard status == .authorized || status == .limited else { throw PhotoLibraryError.denied }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = item.filename
            // Retain the app's original file; deleting an app copy never deletes a Photos asset.
            options.shouldMoveFile = false
            request.addResource(with: item.kind == .photo ? .photo : .video, fileURL: item.url, options: options)
            request.creationDate = item.createdAt
        }
    }
}
