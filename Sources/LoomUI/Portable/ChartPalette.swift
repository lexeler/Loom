import Foundation
import LoomGeometry
import LoomCore

struct ChartPalette {
    let isDark: Bool
    let text: LoomColor
    let secondary: LoomColor
    let accent: LoomColor
    let card: LoomColor
    let background: LoomColor
    let separator: LoomColor
    let surface: LoomColor
    let gridLine: LoomColor
    let baseLine: LoomColor
    let barGridLine: LoomColor
    let hoverLine: LoomColor
    let tooltipBackground: LoomColor
    let tooltipBorder: LoomColor
    let tooltipShadowOpacity: Float
    let previewTint: LoomColor
    let previewFrame: LoomColor
    let previewHandle: LoomColor
    let zoomOutBackground: LoomColor
    let zoomOutBorder: LoomColor
    let skeletonBase: LoomColor
    let skeletonShine: LoomColor

    init(theme: LoomTheme) {
        self.isDark = theme.isDark
        self.text = theme.color(nil, default: "text")
        self.secondary = theme.color(nil, default: "secondary")
        self.accent = theme.color(nil, default: "accent")
        self.card = theme.color(nil, default: "card")
        self.background = theme.color(nil, default: "background")
        self.separator = theme.color(nil, default: "separator")
        self.surface = theme.color(nil, default: "surface")
        let colors = ChartColors(dark: theme.isDark)
        self.gridLine = LoomTheme.chartColor(colors.gridLine)
        self.baseLine = LoomTheme.chartColor(colors.baseLine)
        self.barGridLine = LoomTheme.chartColor(colors.barGridLine)
        self.hoverLine = baseLine
        self.tooltipBackground = card.copy(alpha: CGFloat(colors.tooltipOpacity)) ?? card
        self.tooltipBorder = LoomTheme.chartColor(colors.tooltipBorder)
        self.tooltipShadowOpacity = Float(colors.tooltipShadow.alpha)
        let track = theme.color(nil, default: "track")
        self.previewTint = track.copy(alpha: LoomChartTextCacheRuntimePlan.previewTintAlpha) ?? track
        self.previewFrame = LoomTheme.chartColor(colors.previewFrame)
        self.previewHandle = LoomTheme.chartColor(colors.previewHandle)
        self.zoomOutBackground = LoomTheme.chartColor(colors.zoomOutBackground)
        self.zoomOutBorder = LoomTheme.chartColor(colors.zoomOutBorder)
        self.skeletonBase = LoomTheme.chartColor(colors.skeletonBase)
        self.skeletonShine = LoomTheme.chartColor(colors.skeletonShine)
    }

    subscript(line: ChartAxisLine) -> LoomColor {
        switch line {
        case .grid: return gridLine
        case .barGrid: return barGridLine
        case .baseline: return baseLine
        }
    }

    func seriesColor(_ s: ChartSeries, index: Int, theme: LoomTheme) -> LoomColor {
        ChartColors.ink(of: s, at: index, dark: isDark, resolve: theme.colorOrNil, tint: LoomTheme.chartColor)
    }
}

extension LoomTheme {
    static func chartColor(_ tint: ChartTint) -> LoomColor { rgb(tint.rgb, CGFloat(tint.alpha)) }
}
