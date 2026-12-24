enum AsepriteBlend {
    static func color(_ red: UInt8, _ green: UInt8, _ blue: UInt8, _ alpha: UInt8) -> UInt32 { UInt32(red) << 24 | UInt32(green) << 16 | UInt32(blue) << 8 | UInt32(alpha) }

    static func product(_ a: Int, _ b: Int) -> Int {
        let whole = a * b + 128
        return (whole + whole >> 8) >> 8
    }

    static func over(_ below: UInt32, _ above: UInt32, _ opacity: Int, _ mode: Int) -> UInt32 {
        let cover = product(Int(above & 255), opacity), ground = Int(below & 255)
        guard cover > 0 else { return below }
        guard ground > 0 else { return above & ~255 | UInt32(cover) }
        let back = channels(below)
        var front = channels(above)
        if mode != 0 {
            let mixed = blend(back, front, mode)
            front = ground == 255 ? mixed : front &+ (mixed &- front) &* ground / 255
        }
        let alpha = cover + ground - product(ground, cover), result = back &+ (front &- back) &* cover / alpha
        return UInt32(result.x) << 24 | UInt32(result.y) << 16 | UInt32(result.z) << 8 | UInt32(alpha)
    }

    private static func channels(_ color: UInt32) -> SIMD3<Int> { SIMD3(Int(color >> 24), Int(color >> 16 & 255), Int(color >> 8 & 255)) }

    private static func blend(_ below: SIMD3<Int>, _ above: SIMD3<Int>, _ mode: Int) -> SIMD3<Int> {
        switch mode {
        case 12: return light(saturated(above, spread(below)), luminance(below))
        case 13: return light(saturated(below, spread(above)), luminance(below))
        case 14: return light(above, luminance(below))
        case 15: return light(below, luminance(above))
        default: return SIMD3(single(below.x, above.x, mode), single(below.y, above.y, mode), single(below.z, above.z, mode))
        }
    }

    private static func ratio(_ a: Int, _ b: Int) -> Int { a >= b ? 255 : (a * 255 + b / 2) / b }

    private static func single(_ below: Int, _ above: Int, _ mode: Int) -> Int {
        switch mode {
        case 1: return product(below, above)
        case 2: return below + above - product(below, above)
        case 3: return single(above, below, 8)
        case 4: return min(below, above)
        case 5: return max(below, above)
        case 6: return below == 0 ? 0 : ratio(below, 255 - above)
        case 7: return below == 255 ? 255 : 255 - ratio(255 - below, above)
        case 8: return above < 128 ? product(below, above * 2) : single(below, above * 2 - 255, 2)
        case 9: return soft(Double(below) / 255, Double(above) / 255)
        case 10: return abs(below - above)
        case 11: return below + above - 2 * product(below, above)
        case 16: return min(255, below + above)
        case 17: return max(0, below - above)
        case 18: return below == 0 ? 0 : ratio(below, above)
        default: return above
        }
    }

    private static func soft(_ below: Double, _ above: Double) -> Int {
        let curve = below <= 0.25 ? ((16 * below - 12) * below + 4) * below : below.squareRoot()
        let mixed = above <= 0.5 ? below - (1 - 2 * above) * below * (1 - below) : below + (2 * above - 1) * (curve - below)
        return Int(mixed * 255 + 0.5)
    }

    private static func luminance(_ color: SIMD3<Int>) -> Double { 0.3 * Double(color.x) + 0.59 * Double(color.y) + 0.11 * Double(color.z) }
    private static func spread(_ color: SIMD3<Int>) -> Int { color.max() - color.min() }

    private static func saturated(_ color: SIMD3<Int>, _ wanted: Int) -> SIMD3<Double> {
        let low = color.min(), own = color.max() - low
        guard own > 0 else { return .zero }
        return SIMD3<Double>(color &- low) * Double(wanted) / Double(own)
    }

    private static func light(_ color: SIMD3<Int>, _ wanted: Double) -> SIMD3<Int> { light(SIMD3<Double>(color), wanted) }

    private static func light(_ color: SIMD3<Double>, _ wanted: Double) -> SIMD3<Int> {
        let shifted = color + (wanted - (0.3 * color.x + 0.59 * color.y + 0.11 * color.z)), low = shifted.min(), high = shifted.max()
        var result = shifted
        if low < 0 { result = wanted + (result - wanted) * wanted / (wanted - low) }
        if high > 255 { result = wanted + (result - wanted) * (255 - wanted) / (high - wanted) }
        return SIMD3<Int>(result.clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255)))
    }
}
