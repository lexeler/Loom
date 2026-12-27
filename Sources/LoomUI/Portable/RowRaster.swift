import LoomCore

public enum LoomRasterSpace {
    static let group = Value.string("row")
    static let thumb = Value.string("thumb")

    static func inRowGroup(_ e: Element) -> Bool {
        guard e.style.mask == thumb else { return false }
        return sequence(first: e, next: \.parent).dropFirst().prefix(6).contains { $0.style.mask == group }
    }

    static func sourceSpace(_ e: Element, window: LoomColorSpace, sRGB: LoomColorSpace, drawsRowThumbInWindowSpace: (String) -> Bool) -> LoomColorSpace? {
        guard window !== sRGB, inRowGroup(e), drawsRowThumbInWindowSpace(e.style.image) else { return nil }
        return window
    }

    static let chromaticThreshold = 24
    static let maxDeepRasterDepth = 6

    static func isChromatic(red: Double, green: Double, blue: Double) -> Bool {
        (max(red, green, blue) - min(red, green, blue)) * 255 > Double(chromaticThreshold)
    }

    static func isChromaticRGBA(_ data: [UInt8]) -> Bool {
        var i = 0
        while i + 2 < data.count {
            let r = Int(data[i]), g = Int(data[i + 1]), b = Int(data[i + 2])
            if max(r, g, b) - min(r, g, b) > chromaticThreshold { return true }
            i += 4
        }
        return false
    }
}
