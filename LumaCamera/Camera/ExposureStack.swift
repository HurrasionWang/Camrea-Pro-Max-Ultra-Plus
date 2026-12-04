import CoreImage
import Foundation
import ImageIO
import Vision

/// Queue-confined. Only an anchor and the running composite are kept at capture resolution.
final class ExposureStack {
    let deadline: TimeInterval
    private(set) var accepted = 0
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var anchor: CGImage?
    private var guide: CGImage?
    private var composite: CGImage?
    private var anchorSharpness = 0.0

    init(seconds: Int) {
        deadline = ProcessInfo.processInfo.systemUptime + Double(seconds)
    }

    func add(_ data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let frame = thumbnail(source, limit: 3072),
              let small = thumbnail(source, limit: 768) else { return }
        let sharpness = edgeEnergy(small)
        guard let anchor, let guide, let composite else {
            setAnchor(frame, guide: small, sharpness: sharpness)
            return
        }
        if accepted <= 2, sharpness > anchorSharpness * 1.45 {
            setAnchor(frame, guide: small, sharpness: sharpness)
            return
        }
        guard frame.width == anchor.width, frame.height == anchor.height,
              sharpness >= anchorSharpness * 0.72 else { return }

        // The request's targeted image floats; the handler supplies the reference image.
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: small)
        guard (try? VNImageRequestHandler(cgImage: guide).perform([request])) != nil,
              let transform = request.results?.first?.alignmentTransform,
              abs(transform.tx) <= CGFloat(small.width) * 0.055,
              abs(transform.ty) <= CGFloat(small.height) * 0.055 else { return }
        let dx = transform.tx * CGFloat(frame.width) / CGFloat(small.width)
        let dy = transform.ty * CGFloat(frame.height) / CGFloat(small.height)
        let base = CIImage(cgImage: anchor)
        let prior = CIImage(cgImage: composite)
        let aligned = CIImage(cgImage: frame)
            .transformed(by: CGAffineTransform(translationX: dx, y: dy))
            .composited(over: base).cropped(to: base.extent)
        // A blurred difference mask protects edges and subjects moving relative to the background.
        let difference = aligned.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: base])
            .applyingGaussianBlur(sigma: 1.4)
        let luma = CIVector(x: 2.55, y: 8.58, z: 0.87, w: 0)
        let mask = difference.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": luma, "inputGVector": luma, "inputBVector": luma,
            "inputBiasVector": CIVector(x: -0.18, y: -0.18, z: -0.18, w: 0)
        ]).applyingFilter("CIColorClamp")
        let stable = base.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: aligned, kCIInputMaskImageKey: mask
        ])
        let mean = prior.applyingFilter("CIDissolveTransition", parameters: [
            kCIInputTargetImageKey: stable, kCIInputTimeKey: 1.0 / Double(accepted + 1)
        ])
        // Materialize each blend so the filter graph never grows with the duration.
        if let image = context.createCGImage(mean, from: base.extent, format: .RGBAh,
                                              colorSpace: colorSpace, deferred: false) {
            self.composite = image
            accepted += 1
        }
    }

    func finish() throws -> CapturedPhoto {
        guard let composite,
              let data = context.jpegRepresentation(of: CIImage(cgImage: composite), colorSpace: colorSpace,
                    options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95]) else {
            throw CaptureFailure.noPhotoData
        }
        return CapturedPhoto(data: data, fileExtension: "jpg")
    }

    private func setAnchor(_ frame: CGImage, guide: CGImage, sharpness: Double) {
        anchor = frame
        self.guide = guide
        composite = frame
        accepted = 1
        anchorSharpness = sharpness
    }

    private func thumbnail(_ source: CGImageSource, limit: Int) -> CGImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: limit]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private func edgeEnergy(_ image: CGImage) -> Double {
        let width = 144, height = 144
        var pixels = [UInt8](repeating: 0, count: width * height)
        return pixels.withUnsafeMutableBytes { bytes in
            guard let ctx = CGContext(data: bytes.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return 0 }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let p = bytes.bindMemory(to: UInt8.self)
            var energy = 0.0
            for y in 1..<(height - 1) {
                for x in 1..<(width - 1) {
                    let i = y * width + x
                    let dx = abs(Int(p[i + 1]) - Int(p[i - 1]))
                    let dy = abs(Int(p[i + width]) - Int(p[i - width]))
                    energy += Double(dx + dy)
                }
            }
            return energy
        }
    }
}
