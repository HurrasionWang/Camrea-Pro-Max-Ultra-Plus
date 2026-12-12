import Combine
import UIKit

/// Only the dial observes frame-by-frame updates. CameraView receives normal metering at 4 Hz.
@MainActor
final class ZoomDriver: NSObject, ObservableObject {
    @Published private(set) var value = 1.0
    private(set) var scale = ZoomScale()
    private var deviceID = ""
    private var target = 1.0
    private var link: CADisplayLink?
    private var lastInput = CACurrentMediaTime()
    private let apply: (Double, String, Bool) -> Void

    init(apply: @escaping (Double, String, Bool) -> Void) {
        self.apply = apply
    }

    func configure(deviceID: String, scale: ZoomScale, current: Double) {
        stop()
        self.deviceID = deviceID
        self.scale = scale
        value = scale.clamped(current)
        target = value
    }

    func synchronize(_ reported: Double) {
        guard link == nil, CACurrentMediaTime() - lastInput > 0.35 else { return }
        let actual = scale.clamped(reported)
        if abs(value - actual) > 0.001 { value = actual }
    }

    func select(_ preset: Double) {
        stop()
        lastInput = CACurrentMediaTime()
        value = scale.clamped(preset)
        target = value
        apply(value, deviceID, true)
    }

    func track(_ requested: Double) {
        lastInput = CACurrentMediaTime()
        target = scale.clamped(requested)
        guard link == nil else { return }
        let display = CADisplayLink(target: self, selector: #selector(tick(_:)))
        display.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
        display.add(to: .main, forMode: .common)
        link = display
    }

    @objc private func tick(_ display: CADisplayLink) {
        let dt = max(display.targetTimestamp - display.timestamp, 1.0 / 120)
        let delta = log(target / value)
        let settled = abs(delta) < 0.001
        value = settled ? target : value * exp(delta * (1 - exp(-dt / 0.026)))
        apply(value, deviceID, false)
        if settled { stop() }
    }

    func stop() {
        link?.invalidate()
        link = nil
    }
}
