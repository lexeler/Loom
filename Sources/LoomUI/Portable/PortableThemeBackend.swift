#if LOOM_PORTABLE
import Foundation
import LoomCore

extension LoomTheme {
    public static func systemColors(dark: Bool) -> [String: LoomColor] {
        dark
            ? LoomThemeBackendPolicy.systemColors(blue: rgb(0x0a84ff), teal: rgb(0x40c8e0), orange: rgb(0xff9f0a), yellow: rgb(0xffd60a))
            : LoomThemeBackendPolicy.systemColors(blue: rgb(0x007aff), teal: rgb(0x30b0c7), orange: rgb(0xff9500), yellow: rgb(0xffcc00))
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
        guard let parts = srgbComponents(c)?.map({ CGFloat($0) }) else { return nil }
        let value = max(parts[0], parts[1], parts[2])
        guard value > 0 else { return c }
        let ratio = min(1, LoomThemeBackendPolicy.brightness(value, amount: amount)) / value
        return .loomSRGB(red: parts[0] * ratio, green: parts[1] * ratio, blue: parts[2] * ratio, alpha: parts[3])
    }

    static func mixed(_ from: LoomColor, _ to: LoomColor, _ fraction: CGFloat) -> LoomColor? {
        guard let a = srgbComponents(from), let b = srgbComponents(to) else { return nil }
        return color(ColorRef.blendedComponents(a, b, Double(fraction)))
    }

    static func mixedHSB(_ from: [Double], _ to: [Double], _ fraction: Double) -> LoomColor? {
        color(ColorRef.blendedHSBComponents(from, to, fraction))
    }

    private static func color(_ parts: [Double]) -> LoomColor {
        .loomSRGB(red: CGFloat(parts[0]), green: CGFloat(parts[1]), blue: CGFloat(parts[2]), alpha: CGFloat(parts[3]))
    }
}
#endif
