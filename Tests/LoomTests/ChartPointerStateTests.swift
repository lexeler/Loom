import Foundation
@testable import LoomCore
import XCTest

final class ChartPointerStateTests: XCTestCase {
    enum StepPath: ChartPathBuilder {
        static func polyline(_ points: [CGPoint], closed: Bool) -> [CGPoint] { points }
        static func outline(_ line: [CGPoint], step: Bool) -> [CGPoint] { line }
        static func underlay(_ line: [CGPoint], end: CGPoint, start: CGPoint) -> [CGPoint]? { nil }
        static func rectangles(_ rects: [CGRect]) -> [CGPoint] { [] }
        static func rectangle(_ rect: CGRect) -> [CGPoint] { [] }
    }

    private let data = ChartData(x: [0, 10, 20, 30, 40], series: [
        ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: [1, 2, 3, 4, 5])
    ])
    private let plot = CGRect(x: 20, y: 30, width: 100, height: 60)
    private let viewport = ChartPlotViewport(range: 0...1, left: 0...6, right: nil, leftTicks: [], rightTicks: [])

    func testCartesianHoverFollowsPresentedRangeExceptForBars() {
        let point = CGPoint(x: plot.midX, y: plot.midY)
        for type in [ChartType.line, .bars, .stackedBars] {
            var pointer = ChartPointerState()
            let redrawsBars = type != .line
            func move(_ point: CGPoint?) -> ChartPointerState.HoverUpdate {
                pointer.move(at: point, plotRect: plot, type: type, data: data, options: ChartOptions(), pieSlices: [],
                             presentedRange: 0.5...1, effectiveRange: 0...1)
            }
            XCTAssertEqual(move(point), .cartesian(redrawsBars: redrawsBars))
            XCTAssertEqual(pointer.index, redrawsBars ? 2 : 3)
            XCTAssertEqual(move(point), .unchanged)
            XCTAssertEqual(move(CGPoint(x: plot.minX - 9, y: plot.midY)), .cleared)
            XCTAssertNil(pointer.index)
            XCTAssertEqual(move(nil), .unchanged)
        }
    }

    func testDualAxisStepUsesTrailingBucketAtTheSamePoint() {
        let point = CGPoint(x: plot.minX + 26, y: plot.midY)
        for dualAxis in [false, true] {
            var pointer = ChartPointerState(), options = ChartOptions()
            options.dualAxis = dualAxis
            XCTAssertEqual(pointer.move(at: point, plotRect: plot, type: .step, data: data, options: options, pieSlices: [],
                                        presentedRange: nil, effectiveRange: 0...1), .cartesian(redrawsBars: false))
            XCTAssertEqual(pointer.index, dualAxis ? 1 : 0)
        }
    }

    func testDualAxisStepKeepsTheMarkerAtTheBucketMidpoint() throws {
        let point = CGPoint(x: plot.minX + 26, y: plot.midY)
        var pointer = ChartPointerState(), options = ChartOptions()
        options.dualAxis = true
        XCTAssertEqual(pointer.move(at: point, plotRect: plot, type: .step, data: data, options: options, pieSlices: [],
                                    presentedRange: nil, effectiveRange: viewport.range), .cartesian(redrawsBars: false))
        XCTAssertEqual(pointer.index, 1)
        let overlay = try XCTUnwrap(ChartPlotOverlay(data: data, type: .step, dualAxis: options.dualAxis, visibleMask: [true],
                                                      hoveredIndex: pointer.index, plotRect: plot, viewport: viewport))
        XCTAssertEqual(overlay.x, 30)
        XCTAssertEqual(overlay.crosshairFrame?.minX, 30)
    }

    func testSingleAxisStepHoverAndZoomUseTheNearestSample() throws {
        let cases: [(x: [Double], pointX: CGFloat, index: Int, start: CGFloat, end: CGFloat)] = [
            ([0, 10, 20, 30, 40], 26, 0, 0, 20),
            ([0, 10, 30, 35, 40], 44, 1, 20, 40)
        ]
        for sample in cases {
            let data = ChartData(x: sample.x, series: self.data.series)
            let input = ChartPlotInput(data: data, type: .step, size: plot.size, scale: 1, range: viewport.range,
                                       left: viewport.left, right: viewport.right, weights: [1])
            let path = try XCTUnwrap(ChartPlotLayout<StepPath>().makePaths(input).first).path
            let start = try XCTUnwrap(path.dropFirst(sample.index * 2).first)
            let end = try XCTUnwrap(path.dropFirst(sample.index * 2 + 1).first)
            XCTAssertEqual(start.x, sample.start)
            XCTAssertEqual(end.x, sample.end)
            XCTAssertEqual(start.y, end.y)
            XCTAssertGreaterThan(sample.pointX, end.x)
            let point = CGPoint(x: plot.minX + sample.pointX, y: plot.minY + start.y)
            var pointer = ChartPointerState(), options = ChartOptions()
            options.zoomable = true
            func move() -> ChartPointerState.HoverUpdate {
                pointer.move(at: point, plotRect: plot, type: .step, data: data, options: options, pieSlices: [],
                             presentedRange: nil, effectiveRange: viewport.range)
            }
            XCTAssertEqual(move(), .cartesian(redrawsBars: false))
            XCTAssertEqual(pointer.index, sample.index)
            let click = ChartPointerState.click(at: point, zoomOutButton: .zero, options: options, showsPie: false,
                                                 tooltipFrame: nil, data: data, type: .step) { refresh in
                if refresh { _ = move() }
                return pointer.index
            }
            XCTAssertEqual(click, .zoom(x: sample.x[sample.index], index: sample.index))
            let overlay = try XCTUnwrap(ChartPlotOverlay(data: data, type: .step, dualAxis: options.dualAxis, visibleMask: [true],
                                                         hoveredIndex: sample.index, plotRect: plot, viewport: viewport))
            XCTAssertEqual(overlay.x, end.x)
            XCTAssertEqual(overlay.crosshairFrame?.minX, end.x)
        }
    }

    func testClippedStepKeepsItsMarkerOnThePlotAndZoomAtTheSample() throws {
        let visible = ChartPlotViewport(range: 0.2...0.56, left: viewport.left, right: nil, leftTicks: [], rightTicks: [])
        func overlay(_ index: Int?) -> ChartPlotOverlay? {
            ChartPlotOverlay(data: data, type: .step, dualAxis: false, visibleMask: [true], hoveredIndex: index,
                             plotRect: plot, viewport: visible)
        }

        var pointer = ChartPointerState(), options = ChartOptions()
        options.zoomable = true
        let point = CGPoint(x: plot.minX + plot.width * 0.95, y: plot.midY)
        pointer.move(at: point, plotRect: plot, type: .step, data: data, options: options, pieSlices: [],
                     presentedRange: visible.range, effectiveRange: viewport.range)
        let marker = try XCTUnwrap(overlay(pointer.index))
        XCTAssertEqual(marker.hoveredIndex, 2)
        XCTAssertEqual(marker.x, plot.width)
        XCTAssertEqual(marker.crosshairFrame?.maxX, plot.width)
        XCTAssertEqual(marker.bullets.first?.frame.midX, plot.width)
        XCTAssertEqual(ChartClick.onPlot(index: pointer.index, data: data, type: .step, options: options), .zoom(x: 20, index: 2))
        XCTAssertEqual(overlay(0)?.x, 0)
        XCTAssertNil(overlay(3))
    }

    func testSingleAxisStepKeepsTheNearestSampleAtTheClippedLeftEdge() throws {
        let visible = ChartPlotViewport(range: 0.42...0.70, left: viewport.left, right: nil, leftTicks: [], rightTicks: [])
        var pointer = ChartPointerState(), options = ChartOptions()
        options.zoomable = true
        let point = CGPoint(x: plot.minX + plot.width * 0.1, y: plot.midY)
        pointer.move(at: point, plotRect: plot, type: .step, data: data, options: options, pieSlices: [],
                     presentedRange: visible.range, effectiveRange: viewport.range)
        XCTAssertEqual(pointer.index, 1)
        XCTAssertEqual(ChartClick.onPlot(index: pointer.index, data: data, type: .step, options: options), .zoom(x: 10, index: 1))
        func overlay(_ index: Int?, dualAxis: Bool = false) -> ChartPlotOverlay? {
            ChartPlotOverlay(data: data, type: .step, dualAxis: dualAxis, visibleMask: [true], hoveredIndex: index,
                             plotRect: plot, viewport: visible)
        }
        let marker = try XCTUnwrap(overlay(pointer.index))
        XCTAssertEqual(marker.x, 0)
        XCTAssertEqual(marker.crosshairFrame?.minX, 0)
        XCTAssertEqual(marker.bullets.first?.frame.midX, 0)
        XCTAssertNil(overlay(0))
        XCTAssertNil(overlay(1, dualAxis: true))
    }

    func testDualAxisStepUsesTheActualIntervalOnAnUnevenGrid() throws {
        let irregular = ChartData(x: [10, 20, 100], series: [
            ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: [1, 2, 3]),
            ChartSeries(id: "b", name: "B", color: nil, darkColor: nil, values: [11, 10, 9])
        ])
        let visible = ChartPlotViewport(range: 0.3...0.8, left: viewport.left, right: 0...12, leftTicks: [], rightTicks: [])
        let input = ChartPlotInput(data: irregular, type: .step, size: plot.size, scale: 1, range: visible.range,
                                   left: visible.left, right: visible.right, weights: [1, 1])
        let paths = ChartPlotLayout<StepPath>().makePaths(input)
        let path = try XCTUnwrap(paths.first).path
        let start = try XCTUnwrap(path.dropLast().last)
        let end = try XCTUnwrap(path.last)
        XCTAssertLessThan(start.x, 0)
        XCTAssertGreaterThan(end.x, plot.width)
        XCTAssertEqual(start.y, end.y)
        var pointer = ChartPointerState(), options = ChartOptions()
        options.dualAxis = true
        options.zoomable = true
        let point = CGPoint(x: plot.minX + 5, y: plot.minY + start.y)
        pointer.move(at: point, plotRect: plot, type: .step, data: irregular, options: options, pieSlices: [],
                     presentedRange: visible.range, effectiveRange: viewport.range)
        XCTAssertEqual(pointer.index, 2)
        XCTAssertEqual(ChartClick.onPlot(index: pointer.index, data: irregular, type: .step, options: options), .zoom(x: 100, index: 2))
        let overlay = try XCTUnwrap(ChartPlotOverlay(data: irregular, type: .step, dualAxis: true, visibleMask: [true, true],
                                                     hoveredIndex: pointer.index, plotRect: plot, viewport: visible))
        XCTAssertEqual(overlay.x, 60, accuracy: 1e-6)
        XCTAssertEqual(overlay.bullets.map { $0.frame.midX }, [overlay.x, overlay.x])
        XCTAssertEqual(overlay.bullets.map { $0.frame.midY }, [30, 15])
        XCTAssertEqual(paths.compactMap { $0.path.last?.y }, overlay.bullets.map { $0.frame.midY })
    }

    func testPieHoverReplacesCartesianHoverAndAnimatesLeavingTheCircle() {
        let slice = ChartPieSlice(seriesIndex: 0, sum: 1, fraction: 1, startAngle: 0, endAngle: 2 * .pi, percentText: "100%")
        var pointer = ChartPointerState()
        func move(_ point: CGPoint?, type: ChartType = .pie) -> ChartPointerState.HoverUpdate {
            pointer.move(at: point, plotRect: plot, type: type, data: data, options: ChartOptions(), pieSlices: [slice],
                         presentedRange: nil, effectiveRange: 0...1)
        }
        let inside = CGPoint(x: plot.midX + 30, y: plot.midY)
        let outside = CGPoint(x: plot.midX + 31, y: plot.midY)
        XCTAssertEqual(move(inside, type: .line), .cartesian(redrawsBars: false))
        XCTAssertEqual(move(inside), .pie(.init(sliceCount: 1, slice: 0)))
        XCTAssertNil(pointer.index)
        XCTAssertEqual(pointer.pieSlice, 0)
        XCTAssertEqual(move(inside), .unchanged)
        XCTAssertEqual(move(outside), .pie(.init(sliceCount: 1, slice: nil)))
        XCTAssertNil(pointer.pieSlice)
        XCTAssertEqual(move(inside), .pie(.init(sliceCount: 1, slice: 0)))
        XCTAssertEqual(move(nil), .cleared)
        XCTAssertNil(pointer.pieSlice)
    }

    func testAClickAfterAnErrorOrWithoutASampleOpensNothing() {
        var options = ChartOptions()
        options.zoomable = true
        func click(index: Int?) -> ChartClick {
            ChartPointerState.click(at: CGPoint(x: 50, y: 50), zoomOutButton: .zero, options: options, showsPie: false, tooltipFrame: nil, data: data, type: .line) { _ in index }
        }
        XCTAssertEqual(click(index: 4), .zoom(x: 40, index: 4))
        XCTAssertEqual(click(index: nil), .none)
        XCTAssertEqual(click(index: 5), .none)
        options.zoomed = true
        XCTAssertEqual(click(index: 4), .none)
    }

    func testZoomOutTakesPrecedenceAndDisabledChartsIgnoreClicks() {
        var options = ChartOptions()
        options.zoomed = true
        let button = CGRect(x: 20, y: 8, width: 60, height: 20)
        let point = CGPoint(x: 15, y: 15)
        func click(showsPie: Bool = false, source: ChartData? = nil) -> ChartClick {
            ChartPointerState.click(at: point, zoomOutButton: button, options: options, showsPie: showsPie,
                                    tooltipFrame: plot, data: source ?? data, type: .line) { _ in
                XCTFail("The plot should not receive the click")
                return nil
            }
        }
        XCTAssertEqual(click(), .zoomOut)
        XCTAssertEqual(click(showsPie: true), .closePie)
        XCTAssertEqual(click(source: .empty), .none)
        options.loading = true
        XCTAssertEqual(click(showsPie: true), .none)
        options.loading = false
        options.error = "error"
        XCTAssertEqual(click(), .none)
    }

    func testTooltipPreservesSelectionAndClickOutsideRefreshesIt() {
        var options = ChartOptions()
        options.zoomable = true
        options.zoomToPie = true
        let point = CGPoint(x: plot.midX, y: plot.midY)
        let tooltip = CGRect(x: point.x, y: point.y, width: 12, height: 10)
        var pointer = ChartPointerState()
        _ = pointer.move(at: CGPoint(x: plot.minX, y: plot.midY), plotRect: plot, type: .line, data: data, options: options,
                         pieSlices: [], presentedRange: nil, effectiveRange: 0...1)
        func click(_ type: ChartType, tooltip: CGRect?) -> ChartClick {
            ChartPointerState.click(at: point, zoomOutButton: .zero, options: options, showsPie: false,
                                    tooltipFrame: tooltip, data: data, type: type) { refresh in
                if refresh {
                    _ = pointer.move(at: point, plotRect: plot, type: type, data: data, options: options, pieSlices: [],
                                     presentedRange: nil, effectiveRange: 0...1)
                }
                return pointer.index
            }
        }
        XCTAssertEqual(click(.line, tooltip: tooltip), .zoom(x: 0, index: 0))
        XCTAssertEqual(click(.line, tooltip: nil), .zoom(x: 20, index: 2))
        XCTAssertEqual(click(.percent, tooltip: tooltip), .openPie(ChartPieZoom(around: 2, in: data)))
        XCTAssertEqual(click(.pie, tooltip: tooltip), .none)
    }
}
