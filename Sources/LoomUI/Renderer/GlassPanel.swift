import Foundation
import LoomCore

struct GlassPanel {
    let spec: LoomGlassSpecPolicy
    let fill: Ink
    let line: Ink?
    let frost: Backdrop

    init(_ backdrop: Value, _ palette: Palette, corner: Double = 0) {
        let dark = GlassLook.appearance(backdrop, palette)
        spec = LoomGlassSpecPolicy(backdrop, cornerRadius: CGFloat(corner), backgroundLightness: dark ? 0 : 1)
        let own = spec.tint(in: palette)
        frost = spec.forceBlur ? Backdrop(blur: dark, tint: spec.customTint ? own ?? .clear : .clear) : Backdrop(glass: dark, tint: own ?? .clear)
        let tint = own ?? palette.ink(.token("card"), "card").opaque(spec.untintedAlpha)
        let base = dark ? Ink(0.17, 0.17, 0.18) : Ink(1, 1, 1)
        fill = base.mixed(tint.opaque(1), tint.a).opaque(GlassSetting.reducesTransparency ? 1 : dark ? 0.94 : 0.97)
        line = !spec.border ? nil : dark ? Ink(1, 1, 1, 0.12) : Ink(0, 0, 0, 0.06)
    }

    static func covers(_ backdrop: Value) -> Bool {
        backdrop.asString == "glass" || backdrop.fields?["material"]?.text == "glass" || backdrop.fields?["tint"] != nil
    }

    func radii(_ own: Radii, in size: CGSize) -> Radii {
        own.isZero || spec.explicitRadius != nil ? Radii(Double(spec.radius)).clamped(size) : own
    }
}

extension LoomGlassSpecPolicy {
    var untintedAlpha: Double { Double(max(0, min(1, tintAlpha))) }

    func tint(in palette: Palette) -> Ink? { tint.map { GlassLook.tint($0, palette, alpha: colorAlpha.map { Double($0) }) } }
}

extension Painter {
    func surface(_ backdrop: Value, _ c: Canvas, _ bounds: CGRect, _ own: Radii) {
        let plate = Backdrop(backdrop, palette)?.plate
        guard plate == nil, GlassPanel.covers(backdrop) else {
            var radii = own
            if radii.isZero, let radius = (backdrop.fields?["radius"] ?? backdrop.fields?["cornerRadius"])?.asDouble { radii = Radii(radius).clamped(bounds.size) }
            return c.fill(bounds, radii, plate ?? palette.ink(.token("elevatedBackground"), "card").faded(GlassSetting.reducesTransparency ? 1 : 0.9))
        }
        let panel = panel(backdrop), radii = panel.radii(own, in: bounds.size)
        if panel.spec.shadow { c.shadow(bounds, radii, dx: 0, dy: 1, blur: 6, Ink(0, 0, 0, 0.12)) }
        let hidesBackground = panel.spec.forceBlur && panel.frost.tint.a >= 1
        let frosts = !hidesBackground && (panel.spec.forceBlur ? GlassSetting.blurs : GlassSetting.frosts)
        if frosts, c.isFlat, c.place.isEven { needsWindow = true }
        let isFrosted = frosts && c.backdrop(panel.frost, bounds, radii)
        c.fill(bounds, radii, hidesBackground ? panel.frost.tint : isFrosted ? .clear : panel.fill, border: panel.line == nil ? 0 : 0.5, borderInk: panel.line ?? .clear)
    }

    func panel(_ backdrop: Value) -> GlassPanel {
        flatPanels += 1
        return GlassPanel(backdrop, palette)
    }
}
