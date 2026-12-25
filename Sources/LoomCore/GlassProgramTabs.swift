import Foundation

public struct GlassProgramTabs {
    public static let pad: Double = 28

    public let tabs: GlassTabLens
    public let dark: Bool
    public let canvas: [Double]
    public let scale: Double

    public init(tabs: GlassTabLens, dark: Bool, canvas: [Double], scale: Double) {
        (self.tabs, self.dark, self.canvas, self.scale) = (tabs, dark, canvas, scale)
    }

    public func plan(bar: CGRect, gamma: Double) -> MetalGlassPlan? {
        guard let area = MetalGlassControlScenes.lens(frame: tabs.rect.union(bar), canvas: canvas, scale: scale),
              var lens = tabs.scene(canvas: canvas, scale: scale) else { return nil }
        lens.renderOptions.targetGamma = gamma
        return MetalGlassPlan(scene: area, pad: Self.pad)?.sharing(lens)
    }
}

extension GlassProgramBuilder {
    public func tabHighlight(_ f: GlassProgramTabs, opacity: Double, gamma: Double) -> Bool {
        let rect = f.tabs.rect
        return vibrant(MetalGlassVibrant(matrix: GlassTabInk.highlight(dark: f.dark), clamp: 0, opacity: opacity, shape: (rect, Double(min(rect.width, rect.height)) / 2)),
                       canvas: CGSize(width: f.canvas[0], height: f.canvas[1]), scale: f.scale, gamma: gamma)
    }

    public func tabBackdrop(_ f: GlassProgramTabs, plan: MetalGlassPlan) -> Bool {
        f.tabs.backdrop(canvas: f.canvas, scale: f.scale).map { displacement(plan: plan, $0) } ?? true
    }

    public func tabGlass(_ f: GlassProgramTabs, plan: MetalGlassPlan) -> Bool {
        guard f.tabs.optics >= 1 || tabHighlight(f, opacity: 1 - f.tabs.optics, gamma: plan.root.renderOptions.targetGamma) else { return false }
        return lens(f, .body, plan: plan)
    }

    public func tabInk(_ matrix: [Double], over area: CGRect, press: GlassProgramPress?, canvas: CGSize, scale: Double, gamma: Double) -> Bool {
        guard vibrant(MetalGlassVibrant(matrix: matrix, clamp: 0, shape: (area, 0), floors: true), canvas: canvas, scale: scale, gamma: gamma) else { return false }
        return press.map { light($0, canvas: canvas, scale: scale, gamma: gamma) } ?? true
    }

    public func tabContent(_ f: GlassProgramTabs, bend: Int, plan: MetalGlassPlan) -> Bool {
        let steps = f.tabs.icons(canvas: f.canvas, scale: f.scale)
        return !steps.indices.contains(bend) || displacement(plan: plan, steps[bend], replaces: true)
    }

    public func tabEdge(_ f: GlassProgramTabs, plan: MetalGlassPlan) -> Bool { lens(f, [.fringe, .rim], plan: plan) }

    private func lens(_ f: GlassProgramTabs, _ parts: GlassProgramParts, plan: MetalGlassPlan) -> Bool {
        lens(rect: f.tabs.rect, canvas: f.canvas, scale: f.scale, progress: f.tabs.optics, dark: f.dark, drawsPill: false, followsTabs: true, parts: parts, plan: plan)
    }
}
