import Foundation
@testable import LoomCore
import XCTest

final class ChartHoverOverlayTests: XCTestCase {
    private let data = ChartData(x: [1, 2, 3], series: [
        ChartSeries(id: "a", name: "Joined", color: nil, darkColor: nil, values: [30, 15, 5]),
        ChartSeries(id: "b", name: "Left", color: nil, darkColor: nil, values: [10, 0, 5]),
    ])
    private let slices = [
        ChartPieSlice(seriesIndex: 0, sum: 45, fraction: 0.75, startAngle: 0, endAngle: 4, percentText: "75%"),
        ChartPieSlice(seriesIndex: 1, sum: 15, fraction: 0.25, startAngle: 4, endAngle: 6, percentText: "25%"),
    ]
    private let plot = CGRect(x: 16, y: 40, width: 200, height: 100)

    private func overlay(_ type: ChartType, index: Int?, slice: Int? = nil, mask: [Bool] = [true, true]) -> ChartHoverOverlay {
        let viewport = ChartPlotViewport(range: 0...1, left: 0...30, right: nil, leftTicks: [], rightTicks: [])
        return ChartHoverOverlay(data: data, type: type, dualAxis: false, visibleMask: mask, hoveredIndex: index, hoveredSlice: slice, slices: slices, plotRect: plot, viewport: viewport)
    }

    func testALineShowsItsSampleWithALineBulletsAndATooltip() throws {
        let shown = overlay(.line, index: 1)
        XCTAssertEqual(shown.crosshair, CGRect(x: 100, y: 0, width: 1, height: 100))
        XCTAssertEqual(shown.bullets.map(\.seriesIndex), [0, 1])
        XCTAssertEqual(shown.bullets.map(\.frame), [CGRect(x: 96, y: 46, width: 8, height: 8), CGRect(x: 96, y: 96, width: 8, height: 8)])
        let tooltip = try XCTUnwrap(shown.tooltip)
        XCTAssertEqual(tooltip.index, 1)
        XCTAssertEqual(tooltip.anchorX, 116)
        XCTAssertEqual(overlay(.line, index: 1, mask: [false, true]).bullets.map(\.seriesIndex), [1])
    }

    func testBarsShowOnlyTheTooltip() {
        let shown = overlay(.bars, index: 2)
        XCTAssertNil(shown.crosshair)
        XCTAssertEqual(shown.bullets, [])
        XCTAssertEqual(shown.tooltip?.index, 2)
        XCTAssertEqual(shown.tooltip?.anchorX, 216)
    }

    func testAPieShowsTheTooltipOfItsSliceAndIgnoresTheSample() {
        let shown = overlay(.pie, index: 1, slice: 0)
        XCTAssertNil(shown.crosshair)
        XCTAssertEqual(shown.bullets, [])
        XCTAssertEqual(shown.tooltip?.index, 0)
        XCTAssertEqual(shown.tooltip?.pieSum, 45)
        XCTAssertEqual(shown.tooltip?.anchorX, 50)
        XCTAssertNil(overlay(.pie, index: 1).tooltip)
        XCTAssertNil(overlay(.pie, index: 1, slice: 2).tooltip)
    }

    func testNothingIsShownWithoutASample() {
        for index in [nil, -1, 3] as [Int?] {
            let shown = overlay(.area, index: index, slice: 0)
            XCTAssertNil(shown.crosshair)
            XCTAssertEqual(shown.bullets, [])
            XCTAssertNil(shown.tooltip)
        }
    }

    func testTheTextListsTheVisibleSeriesOrNamesTheSlice() {
        func text(_ type: ChartType, index: Int, mask: [Bool] = [true, true]) -> ChartTooltip? {
            ChartHoverOverlay.tooltipText(data: data, type: type, options: ChartOptions(), visibleMask: mask, zoomed: false, index: index, pieSum: 45)
        }
        XCTAssertEqual(text(.line, index: 0)?.rows.map(\.label), ["Joined", "Left"])
        XCTAssertEqual(text(.line, index: 0)?.rows.map(\.value), ["30", "10"])
        XCTAssertEqual(text(.line, index: 0, mask: [false, true])?.rows.map(\.label), ["Left"])
        XCTAssertNil(text(.line, index: 0, mask: [false, false]))
        XCTAssertNil(text(.line, index: 3))
        XCTAssertEqual(text(.pie, index: 1, mask: [false, false])?.rows.map(\.label), ["Left"])
        XCTAssertEqual(text(.pie, index: 1)?.rows.map(\.value), ["45"])
        XCTAssertNil(text(.pie, index: 2))
    }

    func testTargetOfAHoveredSliceOrSample() throws {
        let plot = CGRect(x: 16, y: 40, width: 200, height: 100)
        let slices = [
            ChartPieSlice(seriesIndex: 0, sum: 12, fraction: 0.4, startAngle: 1, endAngle: 2, percentText: "40%"),
            ChartPieSlice(seriesIndex: 2, sum: 18, fraction: 0.6, startAngle: 2, endAngle: 3, percentText: "60%"),
        ]
        let slice = try XCTUnwrap(ChartTooltipTarget(slice: 1, in: slices, plotRect: plot))
        XCTAssertEqual(slice.index, 2)
        XCTAssertEqual(slice.pieSum, 18)
        XCTAssertEqual(slice.anchorX, 50)
        XCTAssertNil(ChartTooltipTarget(slice: nil, in: slices, plotRect: plot))
        XCTAssertNil(ChartTooltipTarget(slice: 2, in: slices, plotRect: plot))
        XCTAssertNil(ChartTooltipTarget(slice: 0, in: [], plotRect: plot))
        XCTAssertNil(ChartTooltipTarget(slice: 1, in: [slices[0]], plotRect: plot))

        let viewport = ChartPlotViewport(range: 0...1, left: 0...30, right: nil, leftTicks: [], rightTicks: [])
        let overlay = try XCTUnwrap(ChartPlotOverlay(data: data, type: .line, dualAxis: false, visibleMask: [true, true], hoveredIndex: 1, plotRect: plot, viewport: viewport))
        let sample = ChartTooltipTarget(overlay, plotRect: plot)
        XCTAssertEqual(sample.index, 1)
        XCTAssertEqual(sample.pieSum, 0)
        XCTAssertEqual(sample.anchorX, 116)
    }

    func testTheTooltipTurnsToTheFreeSideOnWholePixels() throws {
        func frame(_ anchor: CGFloat, scale: CGFloat = 2) throws -> CGRect {
            let slices = [ChartPieSlice(seriesIndex: 0, sum: 1, fraction: 1, startAngle: 0, endAngle: 1, percentText: "100%")]
            let target = try XCTUnwrap(ChartTooltipTarget(slice: 0, in: slices, plotRect: CGRect(x: 0, y: 0, width: anchor * 4, height: 1)))
            return target.frame(size: CGSize(width: 90, height: 44), plotRect: CGRect(x: 16, y: 40, width: 300, height: 150), containerWidth: 332, scale: scale)
        }
        XCTAssertEqual(try frame(50.4), CGRect(x: 58, y: 45, width: 90, height: 44))
        XCTAssertEqual(try frame(50.4, scale: 1), CGRect(x: 58, y: 45, width: 90, height: 44))
        XCTAssertEqual(try frame(50.75).minX, 58.5)
        XCTAssertEqual(try frame(50.75, scale: 1).minX, 58)
        XCTAssertEqual(try frame(150).minX, 52)
    }

    func testAChartShowsWhatThePointerPickedInTheRangeOnScreen() throws {
        func state(_ type: ChartType, at x: CGFloat) -> ChartInteractionState {
            var state = ChartInteractionState()
            let change = state.prepare(data: data, type: type, options: ChartOptions(), reduceMotion: true)
            state.configure(change, data: data, type: type, options: ChartOptions(), range: .null, visible: .list([.string("a")]))
            _ = state.aim(plotHeight: plot.height, animate: false)
            if type == .pie { _ = state.cutPie() }
            _ = state.hover(at: CGPoint(x: x, y: 90), plotRect: plot, presentedRange: nil)
            return state
        }
        let line = state(.line, at: 116), shown = try XCTUnwrap(line.overlay(plotRect: plot))
        XCTAssertEqual(shown.crosshair, CGRect(x: 100, y: 0, width: 1, height: 100))
        XCTAssertEqual(shown.bullets.map(\.seriesIndex), [0])
        XCTAssertEqual(shown.tooltip?.index, 1)
        let half = ChartPlotViewport(range: 0...0.5, left: 0...60, right: nil, leftTicks: [], rightTicks: [])
        let dragged = try XCTUnwrap(line.overlay(plotRect: plot, viewport: half))
        XCTAssertEqual(dragged.crosshair?.minX, 200)
        XCTAssertEqual(dragged.bullets.map(\.frame.midY), [75])
        let pie = try XCTUnwrap(state(.pie, at: 100).overlay(plotRect: plot))
        XCTAssertEqual(pie.tooltip?.index, 0)
        XCTAssertEqual(pie.tooltip?.pieSum, 50)
        XCTAssertNil(state(.line, at: 400).overlay(plotRect: plot))
    }
}
