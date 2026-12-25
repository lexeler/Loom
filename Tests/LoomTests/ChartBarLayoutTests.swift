import Foundation
@testable import LoomCore
import XCTest

final class ChartBarLayoutTests: XCTestCase {
    private enum Paths: ChartPathBuilder {
        static func polyline(_ points: [CGPoint], closed: Bool) -> [CGRect] { points.map { CGRect(origin: $0, size: .zero) } }
        static func outline(_ line: [CGRect], step: Bool) -> [CGRect] { line }
        static func underlay(_ line: [CGRect], end: CGPoint, start: CGPoint) -> [CGRect]? { nil }
        static func rectangles(_ rects: [CGRect]) -> [CGRect] { rects }
        static func rectangle(_ rect: CGRect) -> [CGRect] { [rect] }
    }

    private func value(_ s: Int, _ i: Int) -> Double { Double((i * 37 + s * 101) % 53) - 6 }

    private func data(_ count: Int, series: Int = 4) -> ChartData {
        ChartData(x: (0..<count).map { Double($0) * 2 }, series: (0..<series).map { s in
            ChartSeries(id: String(s), name: "", color: nil, darkColor: nil, values: (0..<count).map { value(s, $0) })
        })
    }

    private func paths(_ type: ChartType, _ data: ChartData, width: Double, weights: [Double], hover: Int? = nil) -> [ChartSeriesPath<[CGRect]>] {
        ChartPlotLayout<Paths>().makePaths(ChartPlotInput(data: data, type: type, size: CGSize(width: width, height: 100), scale: 1, range: 0...1,
                                                          left: 0...200, right: nil, weights: weights, hoveredIndex: hover))
    }

    func testABucketShowsTheSampleWithTheHighestTotal() {
        let data = data(600), weights = [1, 0, 0.5, 0.25]
        for width in [8, 45, 599] {
            let bars = ChartMath.decimateBars(x: data.x, series: data.series, weights: weights, window: 0..<600, maxBuckets: width, stepInterval: 2)
            XCTAssertEqual(bars.count, width)
            var start = 0
            for bar in bars {
                let end = Int(bar.x / 2) + 1
                let totals = (start..<end).map { i in weights.enumerated().reduce(0) { $0 + max(0, value($1.offset, i)) * $1.element } }
                XCTAssertEqual(bar.index, start + totals.indices.reduce(0) { totals[$1] > totals[$0] ? $1 : $0 })
                XCTAssertEqual(bar.values, weights.enumerated().map { $1 > 0 ? max(0, value($0, bar.index)) * $1 : 0 })
                start = end
            }
            XCTAssertEqual(start, 600)
        }
    }

    func testStackedBarsStandOnEachOtherAndSkipEmptyValues() {
        let data = data(30), weights = [1, 0.5, 0, 1]
        let paths = paths(.stackedBars, data, width: 300, weights: weights)
        XCTAssertEqual(paths.map(\.seriesIndex), [0, 1, 3])
        var bottoms = [Double](repeating: 100, count: 30)
        for path in paths {
            var rects = path.path[...]
            for i in 0..<30 {
                let height = max(0, value(path.seriesIndex, i)) * weights[path.seriesIndex] / 2
                guard height > 0 else { continue }
                guard let rect = rects.popFirst() else { return XCTFail("a bar is missing") }
                XCTAssertEqual(Double(rect.minX), Double(i) * 10, accuracy: 1e-9)
                XCTAssertEqual(Double(rect.maxY), bottoms[i], accuracy: 1e-9)
                XCTAssertEqual(Double(rect.height), max(0.5, height), accuracy: 1e-9)
                bottoms[i] -= height
            }
            XCTAssertTrue(rects.isEmpty)
        }
    }

    func testTheHoveredBarIsOneOfTheDrawnBars() {
        let data = data(400)
        for type in [ChartType.bars, .stackedBars] {
            for (width, hover) in [(60.0, 7), (60, 391), (900, 250)] {
                let paths = paths(type, data, width: width, weights: [1, 0.5, 0, 0.75], hover: hover)
                XCTAssertEqual(paths.map(\.seriesIndex), [0, 1, 3])
                XCTAssertTrue(paths.contains { $0.highlight != nil })
                for path in paths {
                    if let rect = path.highlight?.first { XCTAssertTrue(path.path.contains(rect)) }
                }
            }
        }
    }

    func testAStackWithAFlatTopKeepsTheEdgesInside() {
        let count = 400
        let low = (0..<count).map { $0 % 40 == 21 ? 30.0 : 10 }
        let series = [low, low.map { 50 - $0 }].enumerated().map { ChartSeries(id: String($0), name: "", color: nil, darkColor: nil, values: $1) }
        let x = (0..<count).map(Double.init)
        let result = ChartMath.decimateStacked(x: x, series: series, weights: [1, 1], window: 0..<count, maxBuckets: 40, normalized: false)
        XCTAssertEqual(result.xs.count, 40)
        XCTAssertEqual(result.bands[1], [Double](repeating: 50, count: 40))
        XCTAssertEqual(result.bands[0].filter { $0 == 30 }.count, 10)
    }
}
