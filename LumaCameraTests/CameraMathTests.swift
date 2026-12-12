import XCTest
import UIKit
import ImageIO
@testable import LumaCamera

final class CameraMathTests: XCTestCase {
    func testVideoShutterCannotExceedFrameDuration() {
        let limits = CameraMath.exposureLimits(minimum: 1.0 / 8000, maximum: 1, frameDuration: 1.0 / 30)
        XCTAssertEqual(limits.upperBound, 1.0 / 30, accuracy: 0.000001)
        XCTAssertEqual(CameraMath.clamp(1, lower: limits.lowerBound, upper: limits.upperBound), 1.0 / 30, accuracy: 0.000001)
    }

    func testPhotoShutterUsesActualHardwareLimit() {
        let limits = CameraMath.exposureLimits(minimum: 1.0 / 8000, maximum: 0.333, frameDuration: nil)
        XCTAssertEqual(limits.upperBound, 0.333)
    }

    func testInvalidHardwareValuesCannotCreateInvalidSliderRange() {
        let limits = CameraMath.exposureLimits(minimum: .nan, maximum: -.infinity, frameDuration: .nan)
        XCTAssertGreaterThan(limits.lowerBound, 0)
        XCTAssertTrue(limits.upperBound.isFinite)
        XCTAssertGreaterThanOrEqual(limits.upperBound, limits.lowerBound)
    }

    func testShutterSliderSpansExposureStopsEvenly() {
        let minimum = 1.0 / 8000
        let maximum = 0.5
        let midpoint = CameraMath.logarithmicValue(0.5, minimum: minimum, maximum: maximum)
        XCTAssertEqual(midpoint, sqrt(minimum * maximum), accuracy: 0.000001)
        XCTAssertEqual(CameraMath.logarithmicProgress(midpoint, minimum: minimum, maximum: maximum), 0.5, accuracy: 0.000001)
        XCTAssertEqual(CameraMath.logarithmicValue(-1, minimum: minimum, maximum: maximum), minimum, accuracy: 0.000001)
        XCTAssertEqual(CameraMath.logarithmicValue(2, minimum: minimum, maximum: maximum), maximum, accuracy: 0.000001)
    }

    func testNonfiniteInputDoesNotReachCameraConfiguration() {
        XCTAssertEqual(CameraMath.clamp(.nan, lower: 25, upper: 1600), 25)
        XCTAssertEqual(CameraMath.clamp(.infinity, lower: 25, upper: 1600), 25)
    }

    func testExposureAndRecordingLabels() {
        XCTAssertEqual(CameraMath.shutterLabel(1.0 / 125), "1/125")
        XCTAssertEqual(CameraMath.shutterLabel(2), "2.0 s")
        XCTAssertEqual(CameraMath.shutterLabel(0), "—")
        XCTAssertEqual(CameraMath.durationLabel(65), "01:05")
        XCTAssertEqual(CameraMath.durationLabel(-1), "00:00")
    }
}

final class CaptureFormatTests: XCTestCase {
    func testFourK120HasItsOwnMenuEntry() {
        let choices: Set<VideoSpec> = [.init(height: 2160, fps: 60), .init(height: 2160, fps: 120)]
        XCTAssertEqual(choices.count, 2)
        XCTAssertEqual(VideoSpec(height: 2160, fps: 120).title, "4K · 120 fps")
    }

    func testPhotoLabelsUseBothDimensions() {
        XCTAssertEqual(PhotoSize(width: 4032, height: 3024).label, "12 MP")
        XCTAssertEqual(PhotoSize(width: 8064, height: 6048).label, "48 MP")
    }

    func testStackAndResizingProduceDecodablePhotos() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let frame = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 192), format: format).jpegData(withCompressionQuality: 0.95) { ctx in
            UIColor.darkGray.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 256, height: 192))
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 32, y: 64, width: 68, height: 40))
        }
        let stack = ExposureStack(seconds: 3)
        stack.add(frame)
        XCTAssertEqual(stack.accepted, 1)
        let now = ProcessInfo.processInfo.systemUptime
        XCTAssertFalse(stack.shouldFinish(stability: .moving, now: now))
        XCTAssertTrue(stack.shouldFinish(stability: .moving, now: now + 0.65))
        let fused = try stack.finish()
        let reduced = try fused.resized(longEdge: 128)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(reduced.data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 128)
        XCTAssertEqual(image.height, 96)
    }

    func testStackAcceptsTranslatedDetailAndRejectsAFlatFrame() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 384), format: format)
        func frame(offset: CGFloat, flat: Bool = false) -> Data {
            renderer.jpegData(withCompressionQuality: 0.98) { ctx in
                UIColor.darkGray.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 512, height: 384))
                guard !flat else { return }
                ctx.cgContext.translateBy(x: offset, y: 0)
                for index in 0..<95 {
                    UIColor(white: CGFloat(2 + index % 8) / 10, alpha: 1).setFill()
                    ctx.fill(CGRect(x: (index * 73) % 490, y: (index * 59) % 360,
                                    width: 5 + index % 17, height: 8 + index % 13))
                }
            }
        }
        let stack = ExposureStack(seconds: 30)
        stack.add(frame(offset: 0))
        stack.add(frame(offset: 7))
        XCTAssertEqual(stack.accepted, 2)
        stack.add(frame(offset: 0, flat: true))
        XCTAssertEqual(stack.accepted, 2)
    }

    func testEmptyStackDoesNotSaveCorruptJPEG() {
        let stack = ExposureStack(seconds: 30)
        stack.add(Data([0, 1, 2]))
        XCTAssertEqual(stack.accepted, 0)
        XCTAssertThrowsError(try stack.finish())
    }
}
