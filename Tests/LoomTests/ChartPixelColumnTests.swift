import XCTest
@testable import LoomCore

final class ChartPixelColumnTests: XCTestCase {
    private func plainRuns(_ x: [Double], window: Range<Int>, lower: Double, upper: Double, columns: Int) -> [Range<Int>] {
        var runs: [Range<Int>] = [], last: Int?
        for i in window {
            let column = max(-1, min(columns, Int(((x[i] - lower) * (Double(columns) / (upper - lower))).rounded(.down))))
            if column == last { runs[runs.count - 1] = runs[runs.count - 1].lowerBound..<(i + 1) } else { runs.append(i..<(i + 1)) }
            last = column
        }
        return runs
    }

    func testRunsFollowTheColumnsInsideAndOutsideTheRange() {
        let quarters = (0..<200).map { Double($0) * 0.25 - 10 }
        let uneven = (0..<200).map { index -> Double in Double(index * index) * 0.002 - 3 }
        let backAndForth = (0..<200).map { Double($0 % 23) - Double($0 % 7) * 0.5 }
        for x in [quarters, uneven, backAndForth] {
            for (window, lower, upper, columns) in [(0..<200, 0.0, 20.0, 20), (3..<190, 0, 20, 10), (0..<200, -10, 39.75, 7), (50..<60, 5, 6, 3)] {
                var runs: [Range<Int>] = []
                ChartMath.pixelColumnRuns(x: x, window: window, lowerX: lower, upperX: upper, columns: columns, into: &runs)
                XCTAssertEqual(runs, plainRuns(x, window: window, lower: lower, upper: upper, columns: columns), "\(window), \(lower) to \(upper), \(columns) columns")
            }
        }
    }

    func testSamplesOfAColumnAreItsLowestAndHighest() {
        let y: [Double] = [4, 1, 7, 3, 3, 9, 2, 5, 6]
        let runs = [0..<1, 1..<3, 3..<5, 5..<9]
        for (keepsEnds, expected) in [(false, [0, 1, 2, 3, 5, 6, 8]), (true, [0, 1, 2, 3, 4, 5, 6, 8])] {
            var samples: [Int] = []
            ChartMath.pixelColumnSamples(y: y, runs: runs, preserveColumnEndpoints: keepsEnds, into: &samples)
            XCTAssertEqual(samples, expected)
        }
    }

    func testSeriesRangeCoversBothEndsAndTheBlocksBetween() {
        for (low, high) in [(3, 700), (700, 3), (300, 900), (999, 4), (4, 999), (511, 512)] {
            var values = [Double](repeating: 5, count: 1000)
            values[low] = -2
            values[high] = 9
            let range = ChartSeries(id: "", name: "", color: nil, darkColor: nil, values: values).minMax(in: 1..<1000)
            XCTAssertEqual(range?.min, -2, "lowest at \(low), highest at \(high)")
            XCTAssertEqual(range?.max, 9, "lowest at \(low), highest at \(high)")
        }
    }
}
