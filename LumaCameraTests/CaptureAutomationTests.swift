import XCTest
@testable import LumaCamera

final class CaptureAutomationTests: XCTestCase {
    func testVirtualCameraStartsAtWideAndRespectsLensBoundaries() {
        let scale = ZoomScale(minimumFactor: 1, maximumFactor: 50, multiplier: 0.5, switchFactors: [2, 10])
        XCTAssertEqual(scale.stops, [0.5, 1, 2, 5])
        XCTAssertEqual(scale.hardwareFactor(scale.initial), 2)
        XCTAssertEqual(scale.hardwareFactor(-4), 1)
        XCTAssertEqual(scale.hardwareFactor(99), 50)
        XCTAssertEqual(scale.hardwareFactor(5), 10)
    }

    func testContinuousZoomResponseAndSingleLensLimits() {
        let scale = ZoomScale(minimumFactor: 1, maximumFactor: 12, multiplier: 1, switchFactors: [2])
        XCTAssertEqual(scale.stops, [1, 2])
        XCTAssertEqual(scale.dragged(from: 2, translation: ZoomScale.pointsPerOctave), 1, accuracy: 0.0001)
        XCTAssertEqual(scale.dragged(from: 2, translation: -ZoomScale.pointsPerOctave), 4, accuracy: 0.0001)
        XCTAssertEqual(scale.dragged(from: 2, translation: -900), 12)
        XCTAssertEqual(ZoomScale().dragged(from: 1, translation: -90), 1)
        XCTAssertEqual(ZoomScale.label(0.5), "0.5")
        XCTAssertEqual(ZoomScale.label(2), "2")
        let values = (-100...100).map { scale.dragged(from: 3, translation: Double($0)) }
        XCTAssertEqual(values, values.sorted(by: >))
    }

    func testNightDecisionsRespondToLightStabilityAndZoom() {
        var meter = NightMeter()
        meter.update(iso: 50, shutter: 1.0 / 1000, aperture: 1.8, offset: 0, bias: 0)
        XCTAssertEqual(meter.duration(stability: .supported, zoom: 1), 0)
        meter.update(iso: 2400, shutter: 1.0 / 10, aperture: 1.8, offset: -2, bias: 0)
        XCTAssertEqual(meter.duration(stability: .supported, zoom: 1), 30)
        XCTAssertEqual(meter.duration(stability: .handheld, zoom: 1), 3)
        XCTAssertEqual(meter.duration(stability: .handheld, zoom: 5), 1)
        XCTAssertEqual(meter.duration(stability: .moving, zoom: 1), 0)
        meter.update(iso: 50, shutter: 1.0 / 1000, aperture: 1.8, offset: 0, bias: 0)
        XCTAssertEqual(meter.duration(stability: .handheld, zoom: 1), 0)
        meter.update(iso: 0, shutter: .nan, aperture: 1.8, offset: 0, bias: 0)
        XCTAssertEqual(meter.duration(stability: .supported, zoom: 1), 0)
    }

    func testSmallLightChangesDoNotToggleNightCapture() {
        var meter = NightMeter()
        for ev in [3.5, 3.85, 3.8, 3.94] {
            meter.update(iso: 100, shutter: 1 / exp2(ev), aperture: 1, offset: 0, bias: 0)
            XCTAssertGreaterThan(meter.duration(stability: .handheld, zoom: 1), 0)
        }
    }

    func testMotionRequiresEnoughRecentStableSamples() {
        var window = MotionWindow()
        XCTAssertEqual(window.stability(at: 0), .handheld)
        for i in 0...30 { window.insert(time: Double(i) * 0.05, rotation: 0.001, acceleration: 0.002) }
        XCTAssertEqual(window.stability(at: 1.5), .supported)
        for i in 31...40 { window.insert(time: Double(i) * 0.05, rotation: 0.35, acceleration: 0.01) }
        XCTAssertEqual(window.stability(at: 2), .moving)
        XCTAssertEqual(window.stability(at: 3), .handheld)
    }

    func testAutomaticStackDoesNotOverrideExplicitSettings() {
        for format in [PhotoEncoding.jpeg, .heif] {
            XCTAssertTrue(NightMeter.permitsStack(mode: .photo, encoding: format, flash: .off, manual: false, canFlash: true))
        }
        XCTAssertFalse(NightMeter.permitsStack(mode: .photo, encoding: .raw, flash: .off, manual: false, canFlash: true))
        XCTAssertFalse(NightMeter.permitsStack(mode: .photo, encoding: .jpeg, flash: .auto, manual: false, canFlash: true))
        XCTAssertFalse(NightMeter.permitsStack(mode: .photo, encoding: .jpeg, flash: .off, manual: true, canFlash: true))
        XCTAssertFalse(NightMeter.permitsStack(mode: .video, encoding: .jpeg, flash: .off, manual: false, canFlash: false))
    }
}
