import Foundation

public struct GlassProgramSegmented {
    public static let platterPad: Double = 12
    public static let lensPad: Double = 4

    public var layout: MetalGlassSegmentedLayout
    public var state: MetalGlassSegmentedLens.State
    public var dark: Bool
    public var key: Bool
    public var origin: CGPoint

    public init(layout: MetalGlassSegmentedLayout, state: MetalGlassSegmentedLens.State, dark: Bool, key: Bool, origin: CGPoint) {
        self.layout = layout
        self.state = state
        self.dark = dark
        self.key = key
        self.origin = origin
    }

    public var pillOffset: Double { dark ? 0.08 : -0.08 }
    public var labelOffset: Double { dark ? (key ? 0.95 : 0.2) : (key ? -1 : -0.3) }

    public static func labelBaseline(_ layout: MetalGlassSegmentedLayout, index: Int) -> CGPoint {
        let box = layout.labelTextBox(index)
        return CGPoint(x: box.minX + 1, y: box.minY + 10.75)
    }

    public func flexed(_ p: CGPoint) -> CGPoint {
        let size = layout.controlSize
        let fs = state.platter.scale
        let cc = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        return CGPoint(x: cc.x + fs * (p.x - size.width / 2), y: cc.y + fs * (p.y - size.height / 2))
    }

    public func flexed(_ r: CGRect) -> CGRect {
        let a = flexed(r.origin)
        return CGRect(x: a.x, y: a.y, width: r.width * state.platter.scale, height: r.height * state.platter.scale)
    }

    public func plan(canvas: [Double], scale: Double, zoom: Double = 1, gamma: Double) -> (plan: MetalGlassPlan, platter: MetalGlassScene)? {
        guard let base = MetalGlassControlScenes.platter(layout.size, dark: dark, key: key) else { return nil }
        return plan(platter: base, canvas: canvas, scale: scale, zoom: zoom, gamma: gamma)
    }

    public func plan(platter base: MetalGlassScene, canvas: [Double], scale: Double, zoom: Double = 1, gamma: Double) -> (plan: MetalGlassPlan, platter: MetalGlassScene)? {
        var platter = base
        let size = layout.controlSize
        let pr = flexed(CGRect(origin: .zero, size: size))
        platter.canvas = canvas
        platter.scale = scale * zoom
        platter.elements[0].frame = [Double(pr.minX), Double(pr.minY), Double(pr.width), Double(pr.height)]
        platter.elements[0].cornerRadius = Double(pr.height) / 2
        platter.renderOptions.targetGamma = gamma
        let edge = MetalGlassRecipe.edgeHighlight(scale: scale)
        platter.inputs.numbers[.keyFillHighlightHeight] = edge
        platter.inputs.numbers[.keyFillHighlightEffectOffset] = -edge
        if scale > 2 { platter.inputs.numbers[.keyFillHighlightColorBias] = (platter.inputs.numbers[.keyFillHighlightColorBias] ?? 0) * 1.2 }
        var fixed = platter
        let rest = CGRect(origin: origin, size: size)
        fixed.elements[0].frame = [Double(rest.minX), Double(rest.minY), Double(rest.width), Double(rest.height)]
        guard let shared = MetalGlassPlan(scene: fixed, pad: GlassProgramSegmented.platterPad) else { return nil }
        return (shared.sharing(platter), platter)
    }
}
