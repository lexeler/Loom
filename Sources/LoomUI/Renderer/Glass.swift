import CLoomHost
import Foundation
import LoomCore

public enum GlassBackend: String {
    case gpui, flat
}

public enum GlassSetting {
    public static var requested: GlassBackend?
    static var environment = ProcessInfo.processInfo.environment["LOOM_GLASS"].flatMap(GlassBackend.init)
    static var renderer = ProcessInfo.processInfo.environment["GPUI_RENDERER"]
    static var supported: () -> Bool = { loom_glass_supported() }
    static var isSoftware: () -> Bool = { loom_renderer_is_software() }

    static var systemReducesTransparency = false
    static var reducesTransparency: Bool { systemReducesTransparency || isSoftware() && !choosesGlass }

    private static var choosesGlass: Bool { (requested ?? environment).map { $0 == .gpui } ?? (renderer == "wgpu") }

    static var wanted: GlassBackend { requested ?? environment ?? .gpui }
    static var active: GlassBackend { blurs && supported() ? .gpui : .flat }

    static var blurs: Bool { wanted == .gpui && !reducesTransparency }
    static var frosts: Bool { blurs && !supported() }

    static var summary: String {
        guard wanted != active else { return "glass: \(active.rawValue)" }
        let reason = systemReducesTransparency ? "the system reduces transparency"
            : reducesTransparency ? "the processor draws the window" : "this renderer has no effects for \(wanted.rawValue)"
        return "glass: \(active.rawValue), \(reason)"
    }

    private static var reported: String?

    static func report() {
        guard Log.verbose, summary != reported else { return }
        reported = summary
        Log.warn(summary)
    }
}

public enum GlassHost {
    static var size = CGSize.zero
    public static var scale = 2.0
    public static var capturing = false

    static func canvas(at zoom: Double) -> CGSize { CGSize(width: size.width / zoom, height: size.height / zoom) }
}

typealias GlassLook = MetalGlassLook

extension MetalGlassLook {
    static func appearance(_ value: Value, _ palette: Palette) -> Bool {
        isDark(value, darkTheme: palette.isDark) {
            let ink = palette.ink(.token("background"), "background")
            return 0.2126 * ink.r + 0.7152 * ink.g + 0.0722 * ink.b
        }
    }

    static func isGlass(_ value: Value) -> Bool {
        guard let fields = value.fields else { return false }
        return fields["material"]?.text == "glass" && fields["look"]?.text != "baked" && fields["forceBlur"]?.isTruthy != true
    }

    static func isBaked(_ value: Value) -> Bool {
        guard let fields = value.fields else { return false }
        return fields["material"]?.text == "glass" && fields["look"]?.text == "baked"
    }

    static func tint(_ named: Value, _ palette: Palette, alpha: Double?) -> Ink {
        var tint: Ink
        if let parts = named.asList, parts.count == 3 || parts.count == 4 {
            let c = parts.map { part in part.asDouble.map { $0.isNaN ? 0 : max(0, min(1, $0)) } ?? 0 }
            tint = Ink(c[0], c[1], c[2], c.count == 4 ? c[3] : 1)
        } else {
            tint = palette.ink(ColorRef(named), "card")
        }
        if let alpha, !alpha.isNaN { tint.a = max(0, min(1, alpha)) }
        return tint
    }

    static func of(_ e: Element, _ palette: Palette, keyWindow: Bool, pressed: Bool) -> GlassLook? {
        let value = e.glassBackdrop
        guard isGlass(value) else { return nil }
        return GlassLook(value, cornerRadius: e.style.cornerRadius, dark: appearance(value, palette), keyWindow: keyWindow, interacting: pressed && LoomGlassTouchPlan.isInteractive(e)) { named, alpha in
            let ink = Self.tint(named, palette, alpha: alpha)
            return [ink.r, ink.g, ink.b, ink.a]
        }
    }

    var numbers: [Double] {
        [dark, clear, keyWindow, interacting, clip, contentLensing].map { $0 ? 1 : 0 } + [Double(radius)] + (tint ?? [-1])
    }
}
