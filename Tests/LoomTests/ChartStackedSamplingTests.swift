import XCTest
@testable import LoomCore

final class ChartStackedSamplingTests: XCTestCase {
    private func series(_ values: [Double]) -> ChartSeries {
        ChartSeries(id: "", name: "", color: nil, darkColor: nil, values: values)
    }

    func testWeightedEnvelopeMatchesVisibleScaleAndKeepsSourceColumns() throws {
        let x = (0..<410).map { Double($0 * $0) }
        var a = [Double](repeating: 8, count: x.count)
        var b = [Double](repeating: 4, count: x.count)
        var hidden = [Double](repeating: 0, count: x.count)
        a[3] = 900
        a[13] = 20
        b[13] = 12
        a[17] = -1
        b[17] = 1
        hidden[19] = 1000
        b[405] = 900
        let data = ChartData(x: x, series: [series(a), series(hidden), series(b)])
        let weights = [0.5, 0.001, 1.0]
        let window = 4..<405
        let range = ChartMath.visibleYRange(data: data, type: .stackedArea, visible: [], weights: weights, window: window, dualAxis: false)
        let result = ChartMath.decimateStacked(x: x, series: data.series, weights: weights, window: window, maxBuckets: 16, normalized: false)
        XCTAssertEqual(result.bands.last?.max(), range.left.upperBound)
        XCTAssertEqual(result.bands.last?.min(), 1)
        XCTAssertEqual(result.xs.first, x[4])
        XCTAssertEqual(result.xs.last, x[404])
        XCTAssertEqual(result.bands[0], result.bands[1])
        for (col, coordinate) in result.xs.enumerated() {
            let i = try XCTUnwrap(x.firstIndex(of: coordinate))
            XCTAssertEqual(result.bands[0][col], max(0, a[i]) * 0.5)
            XCTAssertEqual(result.bands[2][col], max(0, a[i]) * 0.5 + b[i])
        }
    }

    func testPercentTracksInteriorBoundaryNotLargestRawTotal() {
        let x = (0..<401).map(Double.init)
        var a = [Double](repeating: 4, count: x.count)
        var b = [Double](repeating: 3, count: x.count)
        var c = [Double](repeating: 5, count: x.count)
        b[9] = 8
        c[9] = 0
        b[13] = 0
        c[13] = 8
        a[17] = 400
        b[17] = 300
        c[17] = 500
        let result = ChartMath.decimateStacked(x: x, series: [a, b, c].map(series), weights: [0.5], window: x.indices, maxBuckets: 17, normalized: true)
        XCTAssertEqual(result.xs.filter { $0 == 9 || $0 == 13 }, [9, 13])
        XCTAssertEqual(result.bands[1].max(), 100)
        XCTAssertEqual(result.bands[1].min(), 20)
        XCTAssertEqual(result.bands[2], [Double](repeating: 100, count: 17))
    }

    func testSingleSeriesPreservesZeroGapAndSpikeAtRepeatedTimes() {
        let x = [Double](repeating: 8, count: 301)
        var values = [Double](repeating: 3, count: x.count)
        values[11] = 90
        values[14] = -1
        for normalized in [false, true] {
            let result = ChartMath.decimateStacked(x: x, series: [series(values)], weights: [], window: x.indices, maxBuckets: 16, normalized: normalized)
            XCTAssertEqual(result.bands[0].min(), 0)
            XCTAssertEqual(result.bands[0].max(), normalized ? 100 : 90)
            if !normalized { XCTAssertEqual(result.bands[0].prefix(3), [3, 90, 0]) }
        }
    }

    func testFlatStackStillShowsChangesInComposition() {
        let x = (0..<401).map(Double.init)
        var a = [Double](repeating: 5, count: x.count)
        a[19] = 1
        a[22] = 9
        let rows = [series(a), series(a.map { 10 - $0 })]
        let result = ChartMath.decimateStacked(x: x, series: rows, weights: [], window: x.indices, maxBuckets: 16, normalized: false)
        XCTAssertEqual(result.bands[0].min(), 1)
        XCTAssertEqual(result.bands[0].max(), 9)
        XCTAssertEqual(result.bands[1], [Double](repeating: 10, count: 16))
    }

    func testEveryInteriorSampleCanSetTheEnvelope() {
        let x = (0..<137).map(Double.init)
        for budget in [16, 17, 26, 73] {
            for i in 1..<(x.count - 1) {
                var values = [Double](repeating: 4, count: x.count)
                values[i] = i.isMultiple(of: 2) ? 0 : 11
                let result = ChartMath.decimateStacked(x: x, series: [series(values)], weights: [0.5], window: x.indices, maxBuckets: budget, normalized: false)
                XCTAssertTrue(result.xs.contains(x[i]), "missing sample \(i) with budget \(budget)")
            }
        }
    }

    func testBudgetsPreserveOrderAndExactSparseOutput() {
        let x = (0..<135).map(Double.init)
        let rows = [series(x.map { $0.truncatingRemainder(dividingBy: 7) }), series(x)]
        for count in [1, 15, 16, 17, 18, 19, 34, 128] {
            let window = 3..<(count + 3)
            for budget in [Int.min, 16, 17, 18, 31, 32, Int.max] {
                let result = ChartMath.decimateStacked(x: x, series: rows, weights: [], window: window, maxBuckets: budget, normalized: false)
                XCTAssertEqual(result.xs.count, min(count, max(16, budget)))
                XCTAssertEqual(result.xs.first, x[3])
                XCTAssertEqual(result.xs.last, x[count + 2])
                XCTAssertTrue(zip(result.xs, result.xs.dropFirst()).allSatisfy(<))
                XCTAssertTrue(result.bands.allSatisfy { $0.count == result.xs.count })
                if count <= max(16, budget) { XCTAssertEqual(result.xs, Array(x[window])) }
            }
        }
    }
    private func noisy(_ count: Int, seed: UInt64) -> [Double] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 58) - 9
        }
    }

    private func plainSamples(_ rows: [[Double]], _ weights: [Double], window: Range<Int>, budget: Int, normalized: Bool) -> [Int] {
        guard window.count > budget else { return Array(window) }
        let pairs = (budget - 2) / 2, interior = window.count - 2 - budget % 2
        var indices = [window.lowerBound], start = window.lowerBound + 1
        for pair in 0..<pairs {
            let end = start + interior / pairs + (pair < interior % pairs ? 1 : 0)
            var boundaries = rows.map { _ in [Double]() }
            for i in start..<end {
                var heights = [Double](), height = 0.0
                for (row, weight) in zip(rows, weights) {
                    height += max(0, row[i]) * weight
                    heights.append(height)
                }
                for layer in rows.indices { boundaries[layer].append(normalized ? (height > 0 ? heights[layer] / height : 0) : heights[layer]) }
            }
            func spread(_ boundary: [Double]) -> Double { boundary.max()! - boundary.min()! }
            var widest = boundaries[rows.count - 1]
            if normalized || spread(widest) == 0 {
                for boundary in boundaries where spread(boundary) > spread(widest) { widest = boundary }
            }
            if end - start > 2, spread(widest) > 0 {
                let low = start + widest.firstIndex(of: widest.min()!)!, high = start + widest.firstIndex(of: widest.max()!)!
                indices += [min(low, high), max(low, high)]
            } else {
                indices += [start, end - 1]
            }
            start = end
        }
        return indices + Array(start..<window.upperBound)
    }

    func testLongStacksKeepTheSamplesOfAPlainSearch() {
        let x = (0..<4400).map(Double.init)
        let rows = (0..<4).map { noisy(x.count, seed: UInt64($0) + 3) }
        let flat = [rows[0].map { max(0, $0) }, rows[0].map { 60 - max(0, $0) }]
        for (values, weights) in [(rows, [1, 0.25, 0.5, 1]), (flat, [1, 1]), ([rows[1]], [0.75])] as [([[Double]], [Double])] {
            for (window, budget) in [(0..<4400, 16), (0..<2600, 60), (7..<2590, 901), (511..<1537, 512), (900..<1000, 200)] {
                for normalized in [false, true] {
                    let result = ChartMath.decimateStacked(x: x, series: values.map(series), weights: weights, window: window, maxBuckets: budget, normalized: normalized)
                    let samples = plainSamples(values, weights, window: window, budget: budget, normalized: normalized)
                    XCTAssertEqual(result.xs, samples.map(Double.init), "\(values.count) rows, \(window), \(budget) columns, normalized: \(normalized)")
                    let tops = samples.map { i in zip(values, weights).reduce(0.0) { $0 + max(0, $1.0[i]) * $1.1 } }
                    if normalized {
                        for (top, share) in zip(tops, result.bands.last!) { XCTAssertEqual(share, top > 0 ? 100 : 0, accuracy: 1e-9) }
                    } else {
                        XCTAssertEqual(result.bands.last, tops)
                    }
                }
            }
        }
    }

    func testBarsOverLongWindowsKeepTheFirstTallestSample() {
        let x = (0..<4400).map(Double.init)
        let rows = (0..<3).map { noisy(x.count, seed: UInt64($0) + 11) }, weights = [1, 0.001, 0.5]
        let totals = x.indices.map { max(0, rows[0][$0]) + max(0, rows[2][$0]) * 0.5 }
        for (window, buckets) in [(0..<4400, 8), (5..<2597, 200), (100..<2600, 2000)] {
            let bars = ChartMath.decimateBars(x: x, series: rows.map(series), weights: weights, window: window, maxBuckets: buckets, stepInterval: 1)
            XCTAssertEqual(bars.count, buckets)
            var start = window.lowerBound
            for bar in bars {
                let end = Int(bar.x) + 1
                var tallest = start
                for index in start..<end where totals[index] > totals[tallest] { tallest = index }
                XCTAssertEqual(bar.index, tallest)
                XCTAssertEqual(bar.values, [max(0, rows[0][bar.index]), 0, max(0, rows[2][bar.index]) * 0.5])
                start = end
            }
            XCTAssertEqual(start, window.upperBound)
        }
    }

    func testStackedRangeFindsTheTallestSumInEveryBlock() {
        for peak in [0, 1, 62, 63, 64, 65, 127, 128, 190, 299] {
            var a = [Double](repeating: 3, count: 300), b = [Double](repeating: -4, count: 300)
            a[peak] = 6
            b[peak] = 9
            let data = ChartData(x: (0..<300).map(Double.init), series: [series(a), series(b)])
            for window in [0..<300, peak..<(peak + 1), max(0, peak - 1)..<300] {
                let range = ChartMath.visibleYRange(data: data, type: .stackedBars, visible: [], weights: [0.5, 1], window: window, dualAxis: false).left
                let alone = ChartMath.visibleYRange(data: ChartData(x: [0, 1], series: [series([12, 12])]), type: .stackedBars, visible: [], weights: nil, window: 0..<2, dualAxis: false).left
                XCTAssertEqual(range, alone, "peak at \(peak) in \(window)")
            }
        }
    }
}
