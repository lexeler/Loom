#if LOOM_PORTABLE
import Foundation
import LoomCore

extension LoomTheme {
    public static func systemColors(dark: Bool) -> [String: LoomColor] {
        let colors = LoomThemeDefaults.colors(dark: dark)
        return LoomThemeDefaults.systemNames.compactMapValues { colors[$0].map(rgba) }
    }

    public static func srgbComponents(_ c: LoomColor) -> [Double]? {
        #if canImport(CoreGraphics)
        guard let space = LoomColorSpace(name: LoomColorSpace.sRGB),
              let c = c.converted(to: space, intent: .defaultIntent, options: nil) else { return nil }
        #endif
        guard let parts = c.components, parts.count == 4 else { return nil }
        return parts.map { Double($0) }
    }

    static func brightness(_ c: LoomColor, _ amount: CGFloat) -> LoomColor? {
        srgbComponents(c).map { LoomColor.loomSRGB(ColorRef.scaledBrightness(SIMD4($0), Double(amount))) }
    }

    static func mixed(_ from: LoomColor, _ to: LoomColor, _ fraction: CGFloat) -> LoomColor? {
        guard let a = srgbComponents(from), let b = srgbComponents(to) else { return nil }
        return .loomSRGB(ColorRef.blendedComponents(SIMD4(a), SIMD4(b), Double(fraction)))
    }

    static func mixedHSB(_ from: SIMD4<Double>, _ to: SIMD4<Double>, _ fraction: Double) -> LoomColor? {
        .loomSRGB(ColorRef.blendedHSBComponents(from, to, fraction))
    }
}
#endif
