import Foundation

enum CaptureMode: String, CaseIterable, Identifiable, Sendable {
    case photo, video
    var id: String { rawValue }
    var title: String { self == .photo ? "照片" : "视频" }
}

struct VideoSpec: Hashable, Identifiable, Sendable {
    let height: Int
    let fps: Int
    var id: Self { self }
    var title: String { "\(height == 2160 ? "4K" : "\(height)p") · \(fps) fps" }
}

enum PhotoEncoding: String, CaseIterable, Sendable {
    case jpeg = "JPEG", heif = "HEIF", raw = "RAW"
}

struct PhotoSize: Hashable, Identifiable, Sendable {
    let width: Int32
    let height: Int32
    var id: Self { self }
    var area: Int64 { Int64(width) * Int64(height) }
    var label: String {
        let megapixels = Double(area) / 1_000_000
        if (47...50).contains(megapixels) { return "48 MP" }
        return "\(Int(megapixels.rounded())) MP"
    }
}

enum FlashChoice: String, CaseIterable, Identifiable, Sendable {
    case off, auto, on
    var id: String { rawValue }
    var title: String {
        switch self { case .off: "关闭"; case .auto: "自动"; case .on: "开启" }
    }
    var symbol: String { self == .off ? "bolt.slash" : self == .auto ? "bolt.badge.a" : "bolt.fill" }
}

enum ProControl: String, CaseIterable, Identifiable {
    case ev, iso, shutter, whiteBalance
    var id: String { rawValue }
    var title: String {
        switch self { case .ev: "EV"; case .iso: "ISO"; case .shutter: "快门"; case .whiteBalance: "WB" }
    }
}

struct LensOption: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let isFront: Bool
}

struct CameraCapabilities: Sendable {
    var mode: CaptureMode = .photo
    var deviceID = ""
    var lenses: [LensOption] = []
    var isFront = false
    var hasFlash = false
    var canUseManualExposure = false
    var canUseManualWhiteBalance = false
    var canStabilizeVideo = false
    var isVideoStabilized = false
    var hasAudio = false
    var minISO: Double = 25
    var maxISO: Double = 1600
    var minShutter: Double = 1.0 / 8000
    var maxShutter: Double = 1.0 / 3
    var minEV: Double = -3
    var maxEV: Double = 3
    var zoomScale = ZoomScale()
    var currentZoom = 1.0
    var formatLabel = "拍摄规格"
    var videoOptions: [VideoSpec] = []
    var videoSpec = VideoSpec(height: 1080, fps: 30)
    var codecs: [String] = []
    var codec = ""
    var encodings: [PhotoEncoding] = []
    var encoding: PhotoEncoding = .jpeg
    var sizes: [PhotoSize] = []
    var size: PhotoSize?
}

struct CameraMetering: Sendable {
    var iso: Double = 100
    var shutter: Double = 1.0 / 125
    var kelvin: Double = 5200
    var zoom: Double = 1
    var nightSeconds = 0
    var ramping = false
}

enum CameraMath {
    static func clamp(_ value: Double, lower: Double, upper: Double) -> Double {
        guard lower.isFinite, upper.isFinite, lower <= upper else { return 0 }
        guard value.isFinite else { return lower }
        return min(max(value, lower), upper)
    }

    static func logarithmicValue(_ progress: Double, minimum: Double, maximum: Double) -> Double {
        guard minimum > 0, maximum >= minimum else { return max(0, minimum) }
        return exp(log(minimum) + clamp(progress, lower: 0, upper: 1) * (log(maximum) - log(minimum)))
    }

    static func logarithmicProgress(_ value: Double, minimum: Double, maximum: Double) -> Double {
        guard minimum > 0, maximum > minimum else { return 0 }
        return clamp(log(max(value, minimum) / minimum) / log(maximum / minimum), lower: 0, upper: 1)
    }

    static func exposureLimits(minimum: Double, maximum: Double, frameDuration: Double?) -> ClosedRange<Double> {
        let lower = minimum.isFinite && minimum > 0 ? minimum : 0.000001
        var upper = maximum.isFinite ? max(lower, maximum) : lower
        if let frameDuration, frameDuration.isFinite, frameDuration > 0 {
            upper = max(lower, min(upper, frameDuration))
        }
        return lower...upper
    }

    static func shutterLabel(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "—" }
        if seconds >= 1 { return String(format: "%.1f s", seconds) }
        return "1/\(max(1, Int((1 / seconds).rounded())))"
    }

    static func durationLabel(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

struct CameraAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}
