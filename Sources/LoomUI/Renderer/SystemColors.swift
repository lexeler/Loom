#if os(macOS)
import AppKit

enum SystemColors {
    static func inks(dark: Bool) -> [String: Ink] {
        let colors: [String: NSColor] = ["systemBlue": .systemBlue, "systemTeal": .systemTeal, "systemOrange": .systemOrange, "systemYellow": .systemYellow]
        var inks: [String: Ink] = [:]
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            inks = colors.compactMapValues { color in
                color.usingColorSpace(.sRGB).map { Ink(Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent)) }
            }
        }
        return inks
    }
}
#endif
