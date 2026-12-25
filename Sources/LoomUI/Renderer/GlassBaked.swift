import Foundation
import LoomCore

struct BakedGlass {
    let key: LoomBakedGlassKey

    init(_ backdrop: Value, _ palette: Palette, corner: Double = 0, size: CGSize, scale: Double = GlassHost.scale) {
        let dark = GlassLook.appearance(backdrop, palette), spec = LoomGlassSpecPolicy(backdrop, cornerRadius: CGFloat(corner), backgroundLightness: dark ? 0 : 1)
        let share = spec.untintedAlpha, tint = spec.tint(in: palette)
        let fill: [CGFloat]
        if dark, tint == nil {
            fill = LoomBakedGlassKey.darkFill(alpha: CGFloat(share))
        } else {
            let ink = tint ?? palette.ink(.token("card"), "card").opaque(share)
            fill = LoomBakedGlassKey.mix([ink.r, ink.g, ink.b, ink.a].map { CGFloat($0) }, dark: dark)
        }
        key = LoomBakedGlassKey(dark: dark, fill: fill, radius: LoomBakedGlassKey.radius(spec.radius, in: size), scale: CGFloat(scale), shadow: spec.shadow, border: spec.border)
    }

    private var fill: Ink { Ink(Double(key.fill[0]), Double(key.fill[1]), Double(key.fill[2]), Double(key.fill[3])) }
    private var line: Ink { Ink(Double(key.hairline.white), Double(key.hairline.white), Double(key.hairline.white), Double(key.hairline.alpha)) }
    private var coat: Ink { key.shadow ? fill.opaque(fill.a * (2 - fill.a)) : fill }

    var inside: Ink {
        guard key.shadow else { return coat }
        let alpha = 1 - (1 - coat.a) * (1 - Double(key.shadowAlpha) * fill.a), share = alpha > 0 ? coat.a / alpha : 0
        return Ink(coat.r * share, coat.g * share, coat.b * share, alpha)
    }

    func rim(height: Double) -> Gradient {
        let radius = Double(key.radius), edge = min(0.5, radius / height), share = radius / (2 * radius + 1), alphas = key.rimAlphas
        func ink(_ at: Double) -> Ink { Ink(1, 1, 1, Double(alphas.top) + Double(alphas.bottom - alphas.top) * at) }
        return Gradient(stops: [(0, ink(0)), (edge, ink(share)), (1 - edge, ink(1 - share)), (1, ink(1))], angle: 180)
    }

    func paint(_ c: Canvas, _ bounds: CGRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radii = Radii(Double(key.radius)).clamped(bounds.size), scale = Double(key.scale)
        if key.shadow {
            c.shadow(bounds, radius: radii.tl, dx: 0, dy: Double(LoomBakedGlassKey.shadowDrop) / scale, blur: Double(LoomBakedGlassKey.shadowBlur) / 2 / scale,
                     Ink(0, 0, 0, Double(key.shadowAlpha) * fill.a))
        }
        c.fill(bounds, radii, coat)
        guard key.border else { return }
        c.fill(bounds.insetBy(dx: -0.5, dy: -0.5), radii.map { $0 + 0.5 }, nil, border: 0.5, borderInk: line)
        c.rim(bounds, radii, rim(height: Double(bounds.height)), width: 1)
    }
}
