import Foundation

/// Viewfinder magnifications use the same scale as the device's display multiplier.
struct ZoomScale: Equatable, Sendable {
    let minimum: Double
    let maximum: Double
    let multiplier: Double
    let stops: [Double]

    init(minimumFactor: Double = 1, maximumFactor: Double = 1, multiplier: Double = 1,
         switchFactors: [Double] = []) {
        let unit = multiplier.isFinite && multiplier > 0 ? multiplier : 1
        let lower = max(1, minimumFactor) * unit
        let upper = max(lower, maximumFactor * unit)
        self.multiplier = unit
        minimum = lower
        maximum = upper
        var presets = [lower, 1.0, 2.0] + switchFactors.map { $0 * unit }
        if upper > lower && upper < 2 { presets.append(upper) }
        var stops = [Double]()
        for value in presets.sorted() where value >= lower && value <= upper {
            if let last = stops.last, value - last < 0.05 { continue }
            stops.append(value)
        }
        self.stops = stops
    }

    var initial: Double { clamped(1) }

    func clamped(_ zoom: Double) -> Double {
        CameraMath.clamp(zoom, lower: minimum, upper: maximum)
    }

    func hardwareFactor(_ zoom: Double) -> Double { clamped(zoom) / multiplier }

    // Equal travel for each doubling of focal length gives finer control at wide angles.
    static let pointsPerOctave = 91.0
    func dragged(from zoom: Double, translation: Double) -> Double {
        let octaves = CameraMath.clamp(-translation / Self.pointsPerOctave, lower: -16, upper: 16)
        return clamped(zoom * exp2(octaves))
    }

    static func label(_ zoom: Double) -> String {
        let rounded = (zoom * 10).rounded() / 10
        return String(format: rounded == rounded.rounded() ? "%.0f" : "%.1f", rounded)
    }
}

enum CameraStability: Sendable {
    case supported, handheld, moving
}

/// An exposure value at ISO 100 estimates scene brightness even when auto-ISO changes.
struct NightMeter {
    private(set) var ev: Double?
    private var active = false

    mutating func update(iso: Double, shutter: Double, aperture: Double, offset: Double, bias: Double) {
        guard iso.isFinite, iso > 0, shutter.isFinite, shutter > 0, aperture.isFinite, aperture > 0,
              offset.isFinite, bias.isFinite else {
            self = NightMeter()
            return
        }
        let sample = log2(100 * aperture * aperture / (iso * shutter)) + min(0, offset) + bias
        guard sample.isFinite else { return }
        if let previous = ev, abs(previous - sample) < 2 {
            ev = 0.65 * previous + 0.35 * sample
        } else {
            ev = sample
        }
        // Hysteresis prevents the moon indicator flickering as exposure settles.
        active = (ev ?? 100) < (active ? 4.2 : 3.7)
    }

    func duration(stability: CameraStability, zoom: Double) -> Int {
        guard active, let ev, stability != .moving else { return 0 }
        if stability == .supported {
            switch ev {
            case ..<(-1.5): return 30
            case ..<0: return 15
            case ..<1: return 8
            case ..<2: return 5
            case ..<3: return 3
            default: return 1
            }
        }
        let seconds = ev < 1.5 ? 3 : ev < 2.8 ? 2 : 1
        return zoom >= 3 ? 1 : seconds
    }

    static func permitsStack(mode: CaptureMode, encoding: PhotoEncoding, flash: FlashChoice,
                             manual: Bool, canFlash: Bool) -> Bool {
        mode == .photo && encoding != .raw && !manual && (flash == .off || !canFlash)
    }
}

struct MotionWindow {
    private var samples: [(time: TimeInterval, movement: Double)] = []

    mutating func insert(time: TimeInterval, rotation: Double, acceleration: Double) {
        guard time.isFinite, rotation.isFinite, acceleration.isFinite else { return }
        samples.removeAll { time - $0.time > 1.6 }
        samples.append((time, max(rotation, acceleration * 2.0)))
    }

    func stability(at time: TimeInterval) -> CameraStability {
        guard let last = samples.last, time - last.time < 0.35 else { return .handheld }
        let recent = samples.suffix(6)
        let activity = recent.reduce(0.0) { $0 + $1.movement } / Double(recent.count)
        if activity > 0.19 { return .moving }
        guard let first = samples.first, last.time - first.time >= 1.15, samples.count >= 18 else {
            return .handheld
        }
        // Ignore the fraction of a second during which the user may have pressed the shutter.
        let settled = samples.dropLast(3)
        let mean = settled.reduce(0.0) { $0 + $1.movement } / Double(settled.count)
        return mean < 0.011 && activity < 0.04 ? .supported : .handheld
    }
}
