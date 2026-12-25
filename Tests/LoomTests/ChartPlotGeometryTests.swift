import XCTest
import LoomCore

final class ChartPlotGeometryTests: XCTestCase {
    private enum Paths: ChartPathBuilder {
        enum Path: Equatable {
            case line([CGPoint], closed: Bool)
            case outline(step: Bool)
            case rects([CGRect])
        }

        static func polyline(_ points: [CGPoint], closed: Bool) -> Path { .line(points, closed: closed) }
        static func outline(_ line: Path, step: Bool) -> Path { .outline(step: step) }
        static func underlay(_ line: Path, end: CGPoint, start: CGPoint) -> Path? {
            guard case let .line(points, false) = line else { return nil }
            return .line(points + [end, start], closed: true)
        }
        static func rectangles(_ rects: [CGRect]) -> Path { .rects(rects) }
        static func rectangle(_ rect: CGRect) -> Path { .rects([rect]) }
    }

    private func input(_ type: ChartType, hover: Int? = nil, preview: Bool = false) -> ChartPlotInput {
        let series = ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: [2, 6, 4])
        return ChartPlotInput(data: ChartData(x: [1, 2, 3], series: [series]), type: type,
                              size: CGSize(width: 60, height: 100), scale: 1, range: 0...1,
                              left: 0...10, right: nil, weights: [1], hoveredIndex: hover, preview: preview)
    }

    func testAreaUnderlayClosesAtBaselineAndPreviewOnlyStrokes() throws {
        let layout = ChartPlotLayout<Paths>()
        let points = [CGPoint(x: 0, y: 80), CGPoint(x: 30, y: 40), CGPoint(x: 60, y: 60)]
        let area = try XCTUnwrap(layout.makePaths(input(.area)).first)
        XCTAssertEqual(area.path, .outline(step: false))
        XCTAssertEqual(area.underlay, .line(points + [CGPoint(x: 60, y: 100), CGPoint(x: 0, y: 100)], closed: true))
        let preview = try XCTUnwrap(layout.makePaths(input(.area, preview: true)).first)
        XCTAssertTrue(preview.stroke)
        XCTAssertEqual(preview.path, .line(points, closed: false))
        XCTAssertNil(preview.underlay)
    }

    func testStepStartsOneIntervalBeforeFirstSample() throws {
        let layout = ChartPlotLayout<Paths>()
        let step = try XCTUnwrap(layout.makePaths(input(.step, preview: true)).first)
        XCTAssertEqual(step.path, .line([CGPoint(x: 0, y: 80), CGPoint(x: 20, y: 80),
                                         CGPoint(x: 20, y: 40), CGPoint(x: 40, y: 40),
                                         CGPoint(x: 40, y: 60), CGPoint(x: 60, y: 60)], closed: false))
    }

    func testBarHighlightDoesNotPersistInCachedPaths() throws {
        let layout = ChartPlotLayout<Paths>()
        let bars = try XCTUnwrap(layout.makePaths(input(.bars, hover: 1)).first)
        XCTAssertEqual(bars.highlight, .rects([CGRect(x: 21, y: 40, width: 18, height: 60)]))
        let next = try XCTUnwrap(layout.makePaths(input(.bars)).first)
        XCTAssertEqual(next.path, bars.path)
        XCTAssertNil(next.highlight)
    }

    func testBarHighlightCoversTheBucketThatMergesTheHoveredSample() throws {
        let series = ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: (1...40).reversed().map(Double.init))
        let input = ChartPlotInput(data: ChartData(x: (0..<40).map(Double.init), series: [series]), type: .bars,
                                   size: CGSize(width: 8, height: 100), scale: 1, range: 0...1,
                                   left: 0...40, right: nil, weights: [1], hoveredIndex: 6)
        let bars = try XCTUnwrap(ChartPlotLayout<Paths>().makePaths(input).first)
        guard case let .rects(rects) = bars.path else { return XCTFail("bars are rectangles") }
        XCTAssertEqual(rects.count, 8)
        XCTAssertEqual(bars.highlight, .rects([rects[1]]))
    }

    func testStackedBarsUseWeightedHeightAndSkipHiddenSeries() {
        let series = [2.0, 9.0, 6.0].enumerated().map { index, value in
            ChartSeries(id: String(index), name: "", color: nil, darkColor: nil, values: [value, value])
        }
        let input = ChartPlotInput(data: ChartData(x: [1, 2], series: series), type: .stackedBars,
                                   size: CGSize(width: 60, height: 100), scale: 1, range: 0...1,
                                   left: 0...10, right: nil, weights: [1, 0, 0.5], hoveredIndex: 1)
        let paths = ChartPlotLayout<Paths>().makePaths(input)
        XCTAssertEqual(paths.map(\.seriesIndex), [0, 2])
        XCTAssertEqual(paths.map(\.highlight), [
            .rects([CGRect(x: 30, y: 80, width: 30.35, height: 20)]),
            .rects([CGRect(x: 30, y: 50, width: 30.35, height: 30)])
        ])
    }

    func testPercentBandReturnsAlongTheBaseline() throws {
        let band = try XCTUnwrap(ChartPlotLayout<Paths>().makePaths(input(.percent)).first)
        XCTAssertEqual(band.path, .line([CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 0), CGPoint(x: 60, y: 0),
                                         CGPoint(x: 60, y: 100), CGPoint(x: 30, y: 100), CGPoint(x: 0, y: 100)], closed: true))
    }

    private func rows(_ type: ChartType, _ values: [[Double]], weights: [Double], columns: CGFloat = 60, preview: Bool = false) -> ChartPlotInput {
        let series = values.enumerated().map { ChartSeries(id: String($0), name: "", color: nil, darkColor: nil, values: $1) }
        return ChartPlotInput(data: ChartData(x: values[0].indices.map(Double.init), series: series), type: type,
                              size: CGSize(width: columns, height: 100), scale: 1, range: 0...1,
                              left: 0...10, right: nil, weights: weights, hoveredIndex: nil, preview: preview)
    }

    func testBandAboveAFadingLayerStartsOnThatLayer() {
        let paths = ChartPlotLayout<Paths>().makePaths(rows(.stackedArea, [[1, 2, 3], [500, 250, 0], [2, 3, 4], [1, 1, 1]], weights: [1, 0.004, 0.5, 1]))
        func band(_ line: [CGFloat], _ base: [CGFloat]) -> Paths.Path {
            let xs: [CGFloat] = [0, 30, 60]
            return .line(zip(xs, line).map { CGPoint(x: $0, y: $1) } + zip(xs, base).reversed().map { CGPoint(x: $0, y: $1) }, closed: true)
        }
        XCTAssertEqual(paths.map(\.seriesIndex), [0, 2, 3])
        XCTAssertEqual(paths.map(\.path), [band([90, 80, 70], [100, 100, 100]), band([60, 55, 50], [70, 70, 70]), band([50, 45, 40], [60, 55, 50])])
    }

    func testStackedAreaStandsOnZeroWhenTheAxisGoesBelowIt() {
        let series = ChartSeries(id: "", name: "", color: nil, darkColor: nil, values: [0, 5, 10])
        let input = ChartPlotInput(data: ChartData(x: [0, 1, 2], series: [series]), type: .stackedArea,
                                   size: CGSize(width: 60, height: 100), scale: 1, range: 0...1,
                                   left: -10...10, right: nil, weights: [1])
        XCTAssertEqual(ChartPlotLayout<Paths>().makePaths(input).map(\.path), [
            .line([CGPoint(x: 0, y: 50), CGPoint(x: 30, y: 25), CGPoint(x: 60, y: 0),
                   CGPoint(x: 60, y: 50), CGPoint(x: 30, y: 50), CGPoint(x: 0, y: 50)], closed: true)
        ])
    }

    func testGroupedBarsStandSideBySideAndLeaveOutEmptyOnes() {
        let paths = ChartPlotLayout<Paths>().makePaths(rows(.bars, [[2, 0, 4], [6, -3, 8], [5, 5, 10]], weights: [1, 0, 0.5]))
        XCTAssertEqual(paths.map(\.seriesIndex), [0, 2])
        XCTAssertEqual(paths.map(\.path), [
            .rects([CGRect(x: 1, y: 80, width: 8.5, height: 20), CGRect(x: 41, y: 60, width: 8.5, height: 40)]),
            .rects([CGRect(x: 10.5, y: 75, width: 8.5, height: 25), CGRect(x: 30.5, y: 75, width: 8.5, height: 25), CGRect(x: 50.5, y: 50, width: 8.5, height: 50)])
        ])
    }

    func testNarrowBarsHaveNoGaps() {
        let paths = ChartPlotLayout<Paths>().makePaths(rows(.bars, [[2, 4, 6]], weights: [1], columns: 12))
        XCTAssertEqual(paths.map(\.path), [.rects([CGRect(x: 0, y: 80, width: 4, height: 20), CGRect(x: 4, y: 60, width: 4, height: 40), CGRect(x: 8, y: 40, width: 4, height: 60)])])
    }

    func testStackedBarsStandOnZeroWhenTheAxisGoesBelowIt() {
        let series = [2.0, 3.0].map { ChartSeries(id: String($0), name: "", color: nil, darkColor: nil, values: [$0, $0]) }
        let input = ChartPlotInput(data: ChartData(x: [1, 2], series: series), type: .stackedBars,
                                   size: CGSize(width: 60, height: 100), scale: 1, range: 0...1,
                                   left: -10...10, right: nil, weights: [1, 1], hoveredIndex: nil, preview: true)
        let paths = ChartPlotLayout<Paths>().makePaths(input)
        XCTAssertEqual(paths.map(\.path), [
            .rects([CGRect(x: 0, y: 40, width: 30.3, height: 10), CGRect(x: 30, y: 40, width: 30.3, height: 10)]),
            .rects([CGRect(x: 0, y: 25, width: 30.3, height: 15), CGRect(x: 30, y: 25, width: 30.3, height: 15)])
        ])
    }

    func testShortSecondSeriesStopsAtItsLastValue() {
        let long = (0..<8).map { Double($0) }
        for columns in [60, 4] as [CGFloat] {
            let paths = ChartPlotLayout<Paths>().makePaths(rows(.line, [long, [9, 7, 5]], weights: [1, 1], columns: columns, preview: true))
            XCTAssertEqual(paths.map(\.seriesIndex), [0, 1])
            guard case let .line(points, false) = paths[1].path else { return XCTFail("a line") }
            XCTAssertEqual(points.map(\.y), [10, 30, 50])
        }
    }
}
