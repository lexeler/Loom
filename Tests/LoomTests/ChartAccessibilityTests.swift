import LoomCore
import XCTest

final class ChartAccessibilityTests: XCTestCase {
    private func assert(_ range: ClosedRange<Double>, _ expected: ClosedRange<Double>, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(range.lowerBound, expected.lowerBound, accuracy: 1e-12, file: file, line: line)
        XCTAssertEqual(range.upperBound, expected.upperBound, accuracy: 1e-12, file: file, line: line)
    }

    private func steps(_ period: ChartAccessibility.Period, from range: ClosedRange<Double>, minRange: Double = 0.05) -> ClosedRange<Double> {
        period.range(from: range, minRange: minRange)
    }

    func testAChartReadsItsTitleAndWhatItShows() {
        var options = ChartOptions()
        XCTAssertEqual(ChartAccessibility(options: options, type: .stackedBars, seriesCount: 3).label, "Chart")
        XCTAssertEqual(ChartAccessibility(options: options, type: .stackedBars, seriesCount: 3).value, "stackedBars, 3 series")
        XCTAssertEqual(ChartAccessibility(options: options, type: .line, seriesCount: nil).value, "line")
        options.title = "Growth"
        options.loading = true
        XCTAssertEqual(ChartAccessibility(options: options, type: .line, seriesCount: 3).label, "Growth")
        XCTAssertEqual(ChartAccessibility(options: options, type: .line, seriesCount: 3).value, "Loading")
        options.error = "Unavailable"
        XCTAssertEqual(ChartAccessibility(options: options, type: .line, seriesCount: 3).value, "Unavailable")
    }

    func testAPreviewReadsItsRangeInWholePercent() {
        XCTAssertEqual(ChartAccessibility(range: 0...1).label, "Chart range")
        XCTAssertEqual(ChartAccessibility(range: 0...1).value, "0%–100%")
        XCTAssertEqual(ChartAccessibility(range: 0.254...0.505).value, "25%–51%")
    }

    func testALegendReadsOnlyTheSeriesThatAreShown() {
        let series = ["Joined", "Left", "Banned"].map { ChartSeries(id: $0, name: $0, color: nil, darkColor: nil, values: []) }
        XCTAssertEqual(ChartAccessibility(series: series, visible: [true, false, true]).value, "Joined, Banned")
        XCTAssertEqual(ChartAccessibility(series: series, visible: [true, false, true]).label, "Chart series")
        XCTAssertEqual(ChartAccessibility(series: series, visible: [false, true]).value, "Left")
        XCTAssertEqual(ChartAccessibility(names: ["Joined", "Left"]).value, "Joined, Left")
    }

    func testPeriodsKeepTheMiddleOfTheRange() {
        assert(steps(.shorter, from: 0.2...0.8), 0.29...0.71)
        assert(steps(.longer, from: 0.29...0.71), 0.2...0.8)
        assert(steps(.whole, from: 0.2...0.3), 0...1)
    }

    func testAShorterPeriodStopsAtTheSmallestRange() {
        assert(steps(.shorter, from: 0.3...0.7, minRange: 0.3), 0.35...0.65)
        assert(steps(.shorter, from: 0.35...0.65, minRange: 0.3), 0.35...0.65)
    }

    func testALongerPeriodStaysInsideTheChart() {
        assert(steps(.longer, from: 0...0.35), 0...0.5)
        assert(steps(.longer, from: 0.65...1), 0.5...1)
        assert(steps(.longer, from: 0.1...0.9), 0...1)
        assert(steps(.longer, from: 0...1), 0...1)
    }

    func testAPreviewOffersPeriodsAndAPieZoomOffersPages() {
        let periods = ChartAccessibility.previewSteps(zoomed: false) { _ in nil }
        XCTAssertEqual(periods.map(\.step), [.period(.shorter), .period(.longer), .period(.whole)])
        XCTAssertEqual(periods.map(\.name), ["Shorter Period", "Longer Period", "Reset Range"])
        let pages = ChartAccessibility.previewSteps(zoomed: true) { _ in nil }
        XCTAssertEqual(pages.map(\.step), [.page(-1), .page(1)])
        XCTAssertEqual(pages.map(\.name), ["Previous", "Next"])
        XCTAssertEqual(ChartAccessibility.previewSteps(zoomed: true) { $0 == "VoiceOver.Common.Next" ? "Weiter" : $0 }.map(\.name), ["Previous", "Weiter"])
    }

    func testALegendOffersEachSeries() {
        let series = ["Joined", "Left"].map { ChartSeries(id: $0.lowercased(), name: $0, color: nil, darkColor: nil, values: []) }
        XCTAssertEqual(ChartAccessibility.seriesSteps(series).map(\.name), ["Joined", "Left"])
        XCTAssertEqual(ChartAccessibility.seriesSteps(series).map(\.step), [.series(0), .series(1)])
    }

    func testEveryPeriodHasItsOwnName() {
        XCTAssertEqual(ChartAccessibility.Period.allCases.map(\.name), ["Shorter Period", "Longer Period", "Reset Range"])
    }
}
