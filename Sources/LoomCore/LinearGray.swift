import Foundation

public enum LoomLinearGray {
    private static let linear: [Float] = (0 ..< 256).map { decode(Float($0) / 255) }
    private static let decodingLines = lines(256) { (Float($0) / 255, linear[min($0, 255)]) }
    private static let encodingLines = lines(Int((1 as Float).bitPattern >> 17) - firstEncoding + 1) { index in
        let start = Float(bitPattern: UInt32(firstEncoding + index) << 17)
        return (start, encode(start))
    }
    private static let firstEncoding = Int((0.0031308 as Float).bitPattern >> 17)
    /// Between two levels a gray this close to the middle is computed exactly. `nearLevel` is off by less than a third of it.
    static let nearMargin: Float = 1 / 32

    static func decode(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4) }
    static func encode(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055 }

    public static func convert(_ bytes: inout [UInt8], width: Int, height: Int, row: Int) -> Bool {
        guard width > 0, height > 0, width <= row / 4, width <= bytes.count / 4,
              height - 1 <= (bytes.count - width * 4) / row else { return false }
        let linear = linear, decoding = decodingLines, encoding = encodingLines
        var last: UInt32 = 0, shade: UInt8 = 0
        for y in 0 ..< height {
            for x in 0 ..< width {
                let i = y &* row &+ x &* 4
                let b = bytes[i], g = bytes[i &+ 1], r = bytes[i &+ 2], a = bytes[i &+ 3]
                if a == 0 || (r == g && g == b) { continue }
                let color = UInt32(b) | UInt32(g) << 8 | UInt32(r) << 16 | UInt32(a) << 24
                if color != last {
                    let level = nearLevel(r, g, b, a, linear, decoding, encoding), whole = level + wholeShift
                    let isClear = abs(level - (whole - wholeShift)) < 0.5 - nearMargin
                    (last, shade) = (color, isClear ? UInt8(truncatingIfNeeded: whole.bitPattern) : gray(r, g, b, a))
                }
                bytes[i] = shade
                bytes[i &+ 1] = shade
                bytes[i &+ 2] = shade
            }
        }
        return true
    }

    @inline(never)
    static func gray(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> UInt8 {
        func light(_ v: UInt8) -> Float { a == 255 ? linear[Int(v)] : decode(min(1, Float(v) / Float(a))) }
        let y = 0.2225 * light(r) + 0.7169 * light(g) + 0.0606 * light(b)
        return UInt8(max(0, min(Float(a), (encode(y) * Float(a)).rounded())))
    }

    static func nearLevel(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> Float { nearLevel(r, g, b, a, linear, decodingLines, encodingLines) }

    @inline(__always)
    private static func nearLevel(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8, _ linear: [Float], _ decoding: [Float], _ encoding: [Float]) -> Float {
        let y: Float, alpha = Float(a)
        if a == 255 {
            y = 0.2225 * linear[Int(r)] + 0.7169 * linear[Int(g)] + 0.0606 * linear[Int(b)]
        } else {
            let scale = 1 / alpha
            func light(_ v: UInt8) -> Float {
                let share = min(1, Float(v) * scale), line = Int((share * 255 - 0.5 + wholeShift).bitPattern & 255) &* 2
                return decoding[line] + decoding[line &+ 1] * share
            }
            y = 0.2225 * light(r) + 0.7169 * light(g) + 0.0606 * light(b)
        }
        guard y > 0.0031308 else { return y * 12.92 * alpha }
        let line = (Int(y.bitPattern >> 17) &- firstEncoding) &* 2
        return (encoding[line] + encoding[line &+ 1] * y) * alpha
    }

    /// Adding this to a number from 0 to 255 leaves the nearest whole number in the low bits.
    private static let wholeShift: Float = 12_582_912

    /// Straight lines through neighboring points of a curve, each as its value at zero and its slope.
    private static func lines(_ count: Int, _ point: (Int) -> (x: Float, y: Float)) -> [Float] {
        var lines: [Float] = [], start = point(0)
        lines.reserveCapacity(count * 2)
        for index in 0 ..< count {
            let end = point(index + 1), slope = (end.y - start.y) / (end.x - start.x)
            lines.append(start.y - slope * start.x)
            lines.append(slope)
            start = end
        }
        return lines
    }

    public static func rgba(_ color: UInt32) -> UInt32 {
        let r = UInt8(color >> 24), g = UInt8(color >> 16 & 0xff), b = UInt8(color >> 8 & 0xff)
        guard r != g || g != b else { return color }
        let shade = UInt32(gray(r, g, b, 255))
        return shade << 24 | shade << 16 | shade << 8 | color & 0xff
    }
}

extension VectorContent {
    public func recolored(_ change: (UInt32) -> UInt32) -> VectorContent {
        func paint(_ paint: VectorPaint) -> VectorPaint {
            if case let .color(color) = paint { return .color(change(color)) }
            return paint
        }
        var made = self
        for i in made.nodes.indices {
            made.nodes[i].fill = paint(made.nodes[i].fill)
            made.nodes[i].stroke = paint(made.nodes[i].stroke)
        }
        for i in made.gradients.indices { made.gradients[i].colors = made.gradients[i].colors.map(change) }
        return made
    }
}
