import XCTest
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
