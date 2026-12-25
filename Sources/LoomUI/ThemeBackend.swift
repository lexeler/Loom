import Foundation
import LoomCore
import LoomCoreAnimationCA

extension LoomTheme {
    static var genericRGB: CGColorSpace? { LoomNativeColors.genericRGB }

    public static func systemColors(dark: Bool) -> [String: CGColor] {
        let system = LoomNativeColors.system(dark: dark)
        return ["systemBlue": system.blue, "systemTeal": system.teal, "systemOrange": system.orange, "systemYellow": system.yellow]
    }

    static func deviceRGB(_ c: CGColor) -> CGColor? {
        LoomNativeColors.deviceRGB(c)
    }

    static func brightness(_ c: CGColor, _ amount: CGFloat) -> CGColor? {
        LoomNativeColors.adjustingBrightness(c) { $0 * amount }
    }

    static func mixedHSB(_ from: SIMD4<Double>, _ to: SIMD4<Double>, _ fraction: Double) -> CGColor? {
        guard let space = genericRGB else { return nil }
        let c = ColorRef.mixedHSBComponents(from, to, fraction)
        return CGColor(colorSpace: space, components: [CGFloat(c.x), CGFloat(c.y), CGFloat(c.z), CGFloat(c.w)])
    }

    public static func srgbComponents(_ c: CGColor) -> [Double]? {
        guard let converted = c.converted(to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil),
              let parts = converted.components, parts.count == 4 else { return nil }
        return parts.map { Double($0) }
    }

    struct MixKey: Hashable {
        let from: LoomColor
        let to: LoomColor
        let fraction: CGFloat
    }

    static var mixes: [MixKey: LoomColor] = [:]

    static func mixed(_ from: LoomColor, _ to: LoomColor, _ fraction: CGFloat) -> LoomColor? {
        let key = MixKey(from: from, to: to, fraction: fraction)
        if let known = mixes[key] { return known }
        guard let blendSpace = genericRGB, let outputSpace = LoomColorSpace(name: LoomColorSpace.sRGB),
              let a = from.converted(to: blendSpace, intent: .defaultIntent, options: nil),
              let b = to.converted(to: blendSpace, intent: .defaultIntent, options: nil),
              let x = a.components, let y = b.components, x.count == 4, y.count == 4,
              let blended = LoomColor(colorSpace: blendSpace, components: (0..<4).map { x[$0] + (y[$0] - x[$0]) * fraction }),
              let made = blended.converted(to: outputSpace, intent: .defaultIntent, options: nil) else { return nil }
        if mixes.count > 64 { mixes.removeAll() }
        mixes[key] = made
        return made
    }
}
