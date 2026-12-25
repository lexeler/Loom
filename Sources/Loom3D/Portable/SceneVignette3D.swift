enum SceneVignette3D {
    private static let fractionBits = 24
    private static let gainScale: UInt32 = 1 << fractionBits
    private static let half = gainScale >> 1

    static func intensity(_ value: Float, linear: Bool = false, ascii: Bool = false) -> Float {
        guard value.isFinite, !linear, !ascii else { return 0 }
        return max(0, min(1, value))
    }
    static func factor(distanceSquared: Float, intensity: Float) -> Float {
        guard distanceSquared > 0.09 else { return 1 }
        let t = max(0, min(1, (distanceSquared.squareRoot() - 0.3) / (0.79 - 0.3)))
        return 1 - intensity * t * t * (3 - 2 * t)
    }
    @inline(__always)
    private static func multiply(_ gain: UInt32, _ index: Int, _ pixels: inout [UInt8]) {
        for c in index..<index + 3 {
            let product = UInt32(pixels[c]) * gain
            let bias = half - 1 + ((product >> fractionBits) & 1)
            pixels[c] = UInt8((product + bias) >> fractionBits)
        }
    }

    final class Gains {
        private var key = (0, 0, Float.zero)
        private var values: [UInt32] = []

        var bytes: Int { values.count * MemoryLayout<UInt32>.stride }

        func clear() {
            key = (0, 0, 0)
            values = []
        }

        func table(width: Int, height: Int, strength: Float) -> [UInt32] {
            if key == (width, height, strength) { return values }
            key = (width, height, strength)
            let w = Float(width), h = Float(height)
            let columns = (width + 1) / 2, rows = (height + 1) / 2
            if values.count != columns * rows { values = Array(repeating: gainScale, count: columns * rows) }
            for y in 0..<rows {
                let v = ((Float(y) + 0.5) / h - 0.5) * 1.12
                for x in 0..<columns {
                    let u = (Float(x) + 0.5) / w - 0.5
                    let k = factor(distanceSquared: u * u + v * v, intensity: strength)
                    values[y * columns + x] = UInt32((k * Float(gainScale)).rounded(.toNearestOrEven))
                }
            }
            return values
        }
    }

    @discardableResult
    static func apply(_ value: Float, width: Int, height: Int, pixels: inout [UInt8], gains: Gains = Gains()) -> Bool {
        let sides = 1...16_384
        let strength = intensity(value)
        guard strength > 0, sides.contains(width), sides.contains(height),
              pixels.count == width * height * 4 else { return false }
        let table = gains.table(width: width, height: height, strength: strength)
        let columns = (width + 1) / 2
        for y in 0..<(height + 1) / 2 {
            let otherY = height - 1 - y
            let row = y * width * 4, otherRow = otherY * width * 4
            for x in 0..<columns {
                let gain = table[y * columns + x]
                if gain == gainScale { continue }
                let otherX = width - 1 - x
                multiply(gain, row + x * 4, &pixels)
                if x != otherX { multiply(gain, row + otherX * 4, &pixels) }
                if y != otherY {
                    multiply(gain, otherRow + x * 4, &pixels)
                    if x != otherX { multiply(gain, otherRow + otherX * 4, &pixels) }
                }
            }
        }
        return true
    }
}
