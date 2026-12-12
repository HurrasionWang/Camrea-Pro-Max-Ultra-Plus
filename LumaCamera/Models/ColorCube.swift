import Foundation

enum LUTError: LocalizedError {
    case fileType, tooLarge, invalid, unsupported, rows, render
    var errorDescription: String? {
        switch self {
        case .fileType: "请从「文件」选择扩展名为 .cube 的 3D LUT。"
        case .tooLarge: "文件过大，支持的上限为 24 MB。"
        case .invalid: "LUT 格式或色彩范围无效，请检查文件。"
        case .unsupported: "仅支持边长 2–65 的 3D LUT，暂不支持 1D 或混合表。"
        case .rows: "颜色行数与 LUT_3D_SIZE 不匹配，文件可能不完整。"
        case .render: "无法完成调色，请更换 LUT 或检查可用存储空间。"
        }
    }
}

struct ColorCube: Sendable {
    let dimension: Int
    let rgba: Data
    let minimum: SIMD3<Float>
    let maximum: SIMD3<Float>
    static let fileLimit = 24 * 1024 * 1024

    /// .cube traverses red first, then green, then blue. CIColorCube expects opaque RGBA floats.
    init(data: Data) throws {
        guard data.count <= Self.fileLimit else { throw LUTError.tooLarge }
        guard var text = String(data: data, encoding: .utf8) else { throw LUTError.invalid }
        if text.first == "\u{feff}" { text.removeFirst() }
        var size = 0, expected = 0
        var values = [Float]()
        var lower: SIMD3<Float>?, upper: SIMD3<Float>?

        func triplet(_ parts: [Substring]) throws -> SIMD3<Float> {
            guard parts.count >= 3,
                  let r = Float(parts[parts.count - 3]), let g = Float(parts[parts.count - 2]),
                  let b = Float(parts[parts.count - 1]), r.isFinite, g.isFinite, b.isFinite,
                  max(abs(r), abs(g), abs(b)) <= 65504 else { throw LUTError.invalid }
            return SIMD3(r, g, b)
        }

        var remainder = text[...]
        while !remainder.isEmpty {
            let end = remainder.firstIndex(where: \.isNewline) ?? remainder.endIndex
            let line = remainder[..<end].prefix(while: { $0 != "#" })
            if end == remainder.endIndex { remainder = "" }
            else { remainder = remainder[remainder.index(after: end)...] }
            let parts = line.split(maxSplits: 4, whereSeparator: \.isWhitespace)
            guard let key = parts.first else { continue }
            switch key {
            case "TITLE":
                guard values.isEmpty else { throw LUTError.invalid }
            case "LUT_1D_SIZE", "LUT_1D_INPUT_RANGE":
                throw LUTError.unsupported
            case "LUT_3D_SIZE":
                guard size == 0, parts.count == 2, let n = Int(parts[1]), (2...65).contains(n)
                else { throw LUTError.unsupported }
                size = n
                expected = n * n * n * 4
                values.reserveCapacity(expected)
            case "DOMAIN_MIN", "DOMAIN_MAX":
                guard values.isEmpty, parts.count == 4 else { throw LUTError.invalid }
                let bound = try triplet(parts)
                if key == "DOMAIN_MIN", lower == nil { lower = bound }
                else if key == "DOMAIN_MAX", upper == nil { upper = bound }
                else { throw LUTError.invalid }
            case "LUT_3D_INPUT_RANGE":
                guard values.isEmpty, parts.count == 3, lower == nil, upper == nil,
                      let lo = Float(parts[1]), let hi = Float(parts[2]),
                      lo.isFinite, hi.isFinite, abs(lo) <= 65504, abs(hi) <= 65504 else { throw LUTError.invalid }
                lower = SIMD3(repeating: lo)
                upper = SIMD3(repeating: hi)
            default:
                guard size != 0, parts.count == 3 else { throw LUTError.invalid }
                guard values.count < expected else { throw LUTError.rows }
                let color = try triplet(parts)
                values.append(color.x)
                values.append(color.y)
                values.append(color.z)
                values.append(1)
            }
        }
        guard size != 0, values.count == expected else { throw LUTError.rows }
        let lo = lower ?? SIMD3<Float>.zero
        let hi = upper ?? SIMD3<Float>(repeating: 1)
        for i in 0..<3 where hi[i] - lo[i] < 0.000001 { throw LUTError.invalid }
        dimension = size
        minimum = lo
        maximum = hi
        rgba = values.withUnsafeBytes { Data($0) }
    }
}

struct LUTGrade: Sendable {
    let name: String
    let cube: ColorCube
    let strength: Double
}

/// Keep a sandbox copy. Files-provider URLs are not valid after security-scoped access ends.
actor LUTFiles {
    private let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("LUTs", isDirectory: true)) {
        self.directory = directory
    }

    func names() throws -> [String] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                           options: [.skipsHiddenFiles])
            .filter { $0.pathExtension.lowercased() == "cube" }
            .map(\.lastPathComponent).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func read(_ url: URL) throws -> Data {
        guard url.isFileURL, url.pathExtension.lowercased() == "cube" else { throw LUTError.fileType }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var result = Data()
        while let chunk = try file.read(upToCount: 256 * 1024), !chunk.isEmpty {
            guard result.count + chunk.count <= ColorCube.fileLimit else { throw LUTError.tooLarge }
            result.append(chunk)
        }
        return result
    }

    func add(_ url: URL) throws -> (name: String, cube: ColorCube) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try read(url)
        let cube = try ColorCube(data: data)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var base = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if base.isEmpty { base = "LUT" }
        while base.utf8.count > 230 { base.removeLast() }
        var name = base + ".cube"
        var suffix = 1
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) {
            suffix += 1
            name = "\(base) \(suffix).cube"
        }
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        return (name, cube)
    }

    func load(_ name: String) throws -> ColorCube {
        guard try names().contains(name) else { throw LUTError.fileType }
        return try ColorCube(data: read(directory.appendingPathComponent(name)))
    }

    func remove(_ name: String) throws {
        guard try names().contains(name) else { throw LUTError.fileType }
        try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }
}
