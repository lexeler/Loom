import Foundation

enum LoomGenericRGB {
    private struct Primaries {
        let red: (Double, Double, Double)
        let green: (Double, Double, Double)
        let blue: (Double, Double, Double)

        func converted(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
            (clamped(red.0 * r + red.1 * g + red.2 * b),
             clamped(green.0 * r + green.1 * g + green.2 * b),
             clamped(blue.0 * r + blue.1 * g + blue.2 * b))
        }
    }

    private static let gamma = 1.8

    private static let fromLinearSRGB = Primaries(
        red: (0.9748595404, 0.0272938328, -0.0021534126),
        green: (-0.0200081405, 1.0542304567, -0.0342222652),
        blue: (0.0016837457, 0.0015554102, 0.9967608709)
    )

    private static let toLinearSRGB = Primaries(
        red: (1.0252417326, -0.0265452433, 0.0013035525),
        green: (0.0194007643, 0.9480088353, 0.0325903520),
        blue: (-0.0017621303, -0.0014344937, 1.0031965971)
    )

    static func components(fromSRGB c: SIMD4<Double>) -> SIMD4<Double> {
        let (r, g, b) = fromLinearSRGB.converted(linear(c.x), linear(c.y), linear(c.z))
        return SIMD4(pow(r, 1 / gamma), pow(g, 1 / gamma), pow(b, 1 / gamma), c.w)
    }

    static func sRGBComponents(_ c: SIMD4<Double>) -> SIMD4<Double> {
        let (r, g, b) = toLinearSRGB.converted(pow(clamped(c.x), gamma), pow(clamped(c.y), gamma), pow(clamped(c.z), gamma))
        return SIMD4(encoded(r), encoded(g), encoded(b), c.w)
    }

    static func sRGB(gray: Double) -> Double { gray >= 1 ? 1 : encoded(pow(clamped(gray), gamma)) }

    private static func linear(_ value: Double) -> Double {
        let value = clamped(value)
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private static func encoded(_ value: Double) -> Double {
        value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
    }
}

private func clamped(_ value: Double) -> Double { max(0, min(1, value)) }

extension ColorRef {
    public static func blendedComponents(_ from: SIMD4<Double>, _ to: SIMD4<Double>, _ t: Double) -> SIMD4<Double> {
        if t <= 0 { return from }
        if t >= 1 { return to }
        let a = LoomGenericRGB.components(fromSRGB: from), b = LoomGenericRGB.components(fromSRGB: to)
        return LoomGenericRGB.sRGBComponents(a + (b - a) * t)
    }

    public static func blendedHSBComponents(_ from: SIMD4<Double>, _ to: SIMD4<Double>, _ t: Double) -> SIMD4<Double> {
        if t <= 0 { return from }
        if t >= 1 { return to }
        return LoomGenericRGB.sRGBComponents(mixedHSBComponents(from, to, t))
    }
}
