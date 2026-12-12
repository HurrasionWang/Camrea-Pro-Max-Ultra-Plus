import SwiftUI
import UIKit
import XCTest
import CoreImage
@testable import LumaCamera

final class FormatAndLUTTests: XCTestCase {
    private let invert = """
    # RGB inverter
    TITLE "Test"
    LUT_3D_SIZE 2
    1 1 1
    0 1 1
    1 0 1
    0 0 1
    1 1 0
    0 1 0
    1 0 0
    0 0 0
    """

    func testCubeOrderAndDomain() throws {
        let text = "\u{feff}DOMAIN_MIN -1 -1 -1\r\nDOMAIN_MAX 1 1 1 # comment\r\n" + invert.replacingOccurrences(of: "\n", with: "\r\n")
        let parsed = try ColorCube(data: Data(text.utf8))
        XCTAssertEqual(parsed.minimum, SIMD3<Float>(repeating: -1))
        XCTAssertEqual(parsed.dimension, 2)
        XCTAssertEqual(parsed.rgba.count, 8 * 4 * 4)
        let first = parsed.rgba.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(8)) }
        XCTAssertEqual(first, [1,1,1,1,0,1,1,1])
        let ranged = try ColorCube(data: Data(("LUT_3D_INPUT_RANGE 0 2\n" + invert).utf8))
        XCTAssertEqual(ranged.maximum, SIMD3<Float>(repeating: 2))
    }

    func testBadCubesAreRejected() {
        let invalid = ["", "LUT_1D_SIZE 2\n" + invert, "LUT_3D_SIZE 99", "LUT_3D_SIZE 2\n0 0 1",
                       invert + "\n1 0 1", "DOMAIN_MIN 0 1 0\n" + invert, "LUT_3D_SIZE 2\n" + invert,
                       invert.replacingOccurrences(of: "0 0 0", with: "nan 0 0")]
        for text in invalid { XCTAssertThrowsError(try ColorCube(data: Data(text.utf8))) }
    }

    func testStoredCubesStayAvailableAfterSourceRemoval() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("我的色彩.CUBE")
        let folder = root.appendingPathComponent("store")
        let files = LUTFiles(directory: folder)
        try Data(invert.utf8).write(to: source)
        let first = try await files.add(source)
        let second = try await files.add(source)
        XCTAssertNotEqual(first.name, second.name)
        try FileManager.default.removeItem(at: source)
        let reopened = LUTFiles(directory: folder)
        let restored = try await reopened.load(first.name)
        XCTAssertEqual(restored.rgba, first.cube.rgba)
        try await reopened.remove(first.name)
        let remaining = try await reopened.names()
        XCTAssertEqual(remaining, [second.name])
    }

    func testRealJPEGIsFilteredAndRawAndZeroStrengthAreUntouched() async throws {
        let cube = try ColorCube(data: Data(invert.utf8))
        let grade = LUTGrade(name: "inverse", cube: cube, strength: 1)
        let raw = CapturedPhoto(data: Data([0,4,9]), fileExtension: "dng")
        let untouched = try await LUTRenderer.shared.photo(raw, grade: grade)
        XCTAssertEqual(untouched.data, raw.data)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 40), format: format).jpegData(withCompressionQuality: 1) { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 40))
        }
        let original = CapturedPhoto(data: data, fileExtension: "jpg")
        let off = LUTGrade(name: "inverse", cube: cube, strength: 0)
        let same = try await LUTRenderer.shared.photo(original, grade: off)
        XCTAssertEqual(same.data, data)
        let rendered = try await LUTRenderer.shared.photo(original, grade: grade)
        let image = try XCTUnwrap(CIImage(data: rendered.data))
        XCTAssertEqual(image.extent.size, CGSize(width: 80, height: 40))
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 5, y: 5, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        XCTAssertLessThan(pixel[0], 20)
        XCTAssertGreaterThan(pixel[1], 235)
        XCTAssertGreaterThan(pixel[2], 235)
    }

    @MainActor
    func testFormatListScrollsEvenWhileSwitching() async throws {
        var caps = CameraCapabilities()
        caps.mode = .video
        caps.videoOptions = [720, 1080, 2160].flatMap { height in
            [24, 30, 60, 120].map { VideoSpec(height: height, fps: $0) }
        }
        caps.codecs = ["HEVC", "H.264", "ProRes 422", "ProRes HQ"]
        let host = UIHostingController(rootView: CaptureFormatList(caps: caps, locked: true, select: { _ in }))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 420))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        func scrollView(in view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
            for child in view.subviews {
                if let match = scrollView(in: child) { return match }
            }
            return nil
        }
        for _ in 0..<20 {
            host.view.layoutIfNeeded()
            if scrollView(in: host.view) != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let scroll = try XCTUnwrap(scrollView(in: host.view))
        XCTAssertTrue(scroll.isScrollEnabled)
        XCTAssertTrue(scroll.panGestureRecognizer.isEnabled)
        let bottom = scroll.contentSize.height - scroll.bounds.height
        scroll.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
        XCTAssertEqual(scroll.contentOffset.y, bottom, accuracy: 1)
    }
}
