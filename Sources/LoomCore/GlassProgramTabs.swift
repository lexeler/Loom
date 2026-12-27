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
