@preconcurrency import AVFoundation
import Foundation
import ImageIO

struct CapturedPhoto: Sendable {
    let data: Data
    let fileExtension: String
}

/// Retained by CameraEngine until didFinishCaptureFor. Delegate callbacks may arrive off its queue.
final class PhotoProcessor: NSObject, AVCapturePhotoCaptureDelegate {
    private let fileExtension: String
    private let completion: (Result<CapturedPhoto, Error>) -> Void
    private var result: Result<CapturedPhoto, Error>?

    init(fileExtension: String, completion: @escaping (Result<CapturedPhoto, Error>) -> Void) {
        self.fileExtension = fileExtension
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error { result = .failure(error); return }
        guard let data = photo.fileDataRepresentation() else {
            result = .failure(CaptureFailure.noPhotoData)
            return
        }
        result = .success(CapturedPhoto(data: data, fileExtension: fileExtension))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error { completion(.failure(error)) }
        else { completion(result ?? .failure(CaptureFailure.noPhotoData)) }
    }
}

enum CaptureFailure: LocalizedError {
    case noCamera, cannotConfigure, noPhotoData, notRunning, busy
    var errorDescription: String? {
        switch self {
        case .noCamera: "未找到可用摄像头。模拟器无法拍照，请使用 iPhone 真机。"
        case .cannotConfigure: "当前摄像头无法完成此配置，请重试或切换镜头。"
        case .noPhotoData: "没有获得照片数据，请重新拍摄。"
        case .notRunning: "相机尚未就绪，请稍后重试。"
        case .busy: "相机正在处理上一项操作，请稍后重试。"
        }
    }
}

extension CapturedPhoto {
    /// Keeps EXIF capture metadata while writing a smaller processed photo. DNG never enters this path.
    func resized(longEdge: Int) throws -> CapturedPhoto {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) else { throw CaptureFailure.noPhotoData }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longEdge]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw CaptureFailure.noPhotoData }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, type, 1, nil) else { throw CaptureFailure.noPhotoData }
        let original = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        var metadata: [CFString: Any] = [kCGImagePropertyOrientation: 1, kCGImageDestinationLossyCompressionQuality: 0.95]
        var exif = original?[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        exif[kCGImagePropertyExifPixelXDimension] = image.width
        exif[kCGImagePropertyExifPixelYDimension] = image.height
        metadata[kCGImagePropertyExifDictionary] = exif
        CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CaptureFailure.noPhotoData }
        return CapturedPhoto(data: encoded as Data, fileExtension: fileExtension)
    }
}
