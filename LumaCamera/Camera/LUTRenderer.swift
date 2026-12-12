@preconcurrency import AVFoundation
import CoreImage
import ImageIO
import UIKit

extension LUTGrade {
    /// The working space is display-referred sRGB. Normalize a non-default .cube domain before lookup.
    func apply(to input: CIImage) -> CIImage {
        let amount = CameraMath.clamp(strength, lower: 0, upper: 1)
        guard amount > 0 else { return input }
        var source = input
        let lo = cube.minimum
        if lo != .zero || cube.maximum != SIMD3<Float>(repeating: 1) {
            let scale = SIMD3<Float>(repeating: 1) / (cube.maximum - lo)
            let offset = -lo * scale
            source = source.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: CGFloat(scale.x), y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: CGFloat(scale.y), z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(scale.z), w: 0),
                "inputBiasVector": CIVector(x: CGFloat(offset.x), y: CGFloat(offset.y), z: CGFloat(offset.z), w: 0)
            ])
        }
        let mapped = source.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": cube.dimension, "inputCubeData": cube.rgba
        ]).cropped(to: input.extent)
        guard amount < 1 else { return mapped }
        return input.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: mapped, kCIInputTimeKey: amount
        ]).cropped(to: input.extent)
    }
}

actor LUTRenderer {
    static let shared = LUTRenderer()
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private lazy var context = CIContext(options: [.workingColorSpace: space, .cacheIntermediates: false])

    private func render(_ input: CIImage, grade: LUTGrade) throws -> CGImage {
        let result = grade.apply(to: input)
        guard let image = context.createCGImage(result, from: input.extent, format: .RGBA8, colorSpace: space)
        else { throw LUTError.render }
        return image
    }

    func preview(_ image: UIImage, grade: LUTGrade) throws -> UIImage {
        guard let cg = image.cgImage else { throw LUTError.render }
        return UIImage(cgImage: try render(CIImage(cgImage: cg), grade: grade))
    }

    func photo(_ original: CapturedPhoto, grade: LUTGrade) throws -> CapturedPhoto {
        guard grade.strength > 0, ["jpg", "heic"].contains(original.fileExtension.lowercased()) else { return original }
        guard let source = CGImageSourceCreateWithData(original.data as CFData, nil),
              let type = CGImageSourceGetType(source),
              let input = CIImage(data: original.data, options: [.applyOrientationProperty: true])
        else { throw LUTError.render }
        let image = try render(input, grade: grade)
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(buffer, type, 1, nil) else { throw LUTError.render }
        let tags = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        var exif = tags?[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        exif[kCGImagePropertyExifPixelXDimension] = image.width
        exif[kCGImagePropertyExifPixelYDimension] = image.height
        exif[kCGImagePropertyExifColorSpace] = 1
        var metadata: [CFString: Any] = [
            kCGImagePropertyOrientation: 1,
            kCGImagePropertyExifDictionary: exif,
            kCGImageDestinationLossyCompressionQuality: 0.96
        ]
        if var tiff = tags?[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            metadata[kCGImagePropertyTIFFDictionary] = tiff
        }
        CGImageDestinationAddImage(destination, image, metadata as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw LUTError.render }
        return CapturedPhoto(data: buffer as Data, fileExtension: original.fileExtension)
    }

    func copy(of item: CaptureItem, grade: LUTGrade, into store: MediaStore) async throws -> CaptureItem {
        guard grade.strength > 0 else { throw LUTError.render }
        if item.kind == .photo {
            let ext = item.url.pathExtension.lowercased()
            guard ["jpg", "heic"].contains(ext) else { throw LUTError.fileType }
            let original = CapturedPhoto(data: try Data(contentsOf: item.url, options: .mappedIfSafe), fileExtension: ext)
            let result = try photo(original, grade: grade)
            try Task.checkCancellation()
            return try await store.store(photo: result)
        }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: output) }
        try await movie(source: item.url, destination: output, grade: grade)
        try Task.checkCancellation()
        return try await store.store(movie: output)
    }

    /// Keep the original movie and its encoding untouched. The grade is applied only to an explicit export.
    func movie(source: URL, destination: URL, grade: LUTGrade) async throws {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality)
        else { throw LUTError.render }
        let ci = context
        let composition = try await AVVideoComposition(applyingFiltersTo: asset) { parameters in
            let image = grade.apply(to: parameters.sourceImage)
            return AVCIImageFilteringResult(resultImage: image, ciContext: ci)
        }
        session.videoComposition = composition
        try Task.checkCancellation()
        try await session.export(to: destination, as: .mov)
    }
}
