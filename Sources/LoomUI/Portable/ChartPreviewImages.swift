import Foundation
import LoomCore

struct ChartPreviewImages<Space: Equatable> {
    private var plotKey: ChartPreviewPlotKey<Space>?
    private var handleKey: ChartPreviewHandleKey<Space>?
    private(set) var redraws = 0

    mutating func invalidatePlot() {
        plotKey = nil
    }

    mutating func updatePlot(_ state: ChartPreviewState, size: CGSize, scale: CGFloat, space: Space, themeIdentity: Int,
                             clear: () -> Void, draw: (ChartPlotInput) -> Bool) {
        var next = plotKey
        let step = state.plotStep(replacing: &next, size: size, scale: max(1, scale), space: space, themeIdentity: themeIdentity)
        switch step {
        case .keep:
            return
        case .clear:
            plotKey = nil
            clear()
        case let .draw(input):
            redraws += 1
            plotKey = draw(input) ? next : nil
        }
    }

    mutating func updateHandles<Image>(size: CGSize, style: ChartVisualStyle, themeIdentity: Int, isDark: Bool,
                                       scale: CGFloat, space: Space, draw: (ChartPreviewHandlePlan) -> Image?) -> (image: Image, scale: CGFloat)? {
        var next = handleKey
        guard let plan = ChartPreviewHandlePlan(replacing: &next, size: size, style: style, themeIdentity: themeIdentity,
                                                isDark: isDark, contentsScale: scale, space: space),
              let image = draw(plan) else { return nil }
        handleKey = next
        return (image, plan.scale)
    }
}
