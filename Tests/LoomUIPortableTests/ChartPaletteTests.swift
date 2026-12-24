import LoomCore
@testable import LoomUI
import XCTest

final class ChartPaletteTests: XCTestCase {
    func testAxesAndOverlaysInBothThemes() {
        for theme in [LoomTheme.light, LoomTheme.dark] {
            let palette = ChartPalette(theme: theme)
            let colors = ChartColors(dark: theme.isDark)
            XCTAssertEqual(palette.isDark, theme.isDark)
            for axis in [ChartAxisLine.grid, .barGrid, .baseline] {
                let tint = colors[axis]
                XCTAssertEqual(palette[axis], LoomTheme.rgb(tint.rgb, CGFloat(tint.alpha)))
            }
            XCTAssertEqual(palette.hoverLine, palette[.baseline])
            XCTAssertEqual(palette.tooltipBackground, theme.color(nil, default: "card").copy(alpha: CGFloat(colors.tooltipOpacity)))
            XCTAssertEqual(palette.tooltipShadowOpacity, Float(colors.tooltipShadow.alpha))
            XCTAssertEqual(palette.previewTint, theme.color(nil, default: "track").copy(alpha: 0.4))
            XCTAssertEqual(palette.secondary, theme.color(nil, default: "secondary"))
        }
    }

    func testSeriesUsesThemedColorThenResolvesFallbacks() {
        let series = ChartSeries(id: "a", name: "A", color: .token("accent"), darkColor: .token("text"), values: [])
        let plain = ChartSeries(id: "b", name: "B", color: .token("secondary"), darkColor: nil, values: [])
        let automatic = ChartSeries(id: "c", name: "C", color: nil, darkColor: nil, values: [])
        for theme in [LoomTheme.light, LoomTheme.dark] {
            let palette = ChartPalette(theme: theme)
            XCTAssertEqual(palette.seriesColor(series, index: 0, theme: theme), theme.isDark ? palette.text : palette.accent)
            XCTAssertEqual(palette.seriesColor(plain, index: 1, theme: theme), palette.secondary)
            XCTAssertEqual(palette.seriesColor(automatic, index: 10, theme: theme), LoomTheme.rgb(ChartColors.fallbackSeries(10).rgb))
        }
    }
}
