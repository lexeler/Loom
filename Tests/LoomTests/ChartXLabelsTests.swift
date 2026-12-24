import XCTest
@testable import LoomCore

final class ChartXLabelsTests: XCTestCase {
    private let x = (0..<2_000).map { 1_700_006_400 + Double($0) * 86_400 }

    private func ticks(_ labels: inout ChartXLabels, _ range: ClosedRange<Double>, format: ChartXFormat = .auto, locale: Locale = .current,
                       timeZone: TimeZone = .current) -> [ChartXTick] {
        labels.ticks(x: x, plotWidth: 600, sideInset: 16, xFormat: format, stepInterval: 86_400, range: range, type: .line, locale: locale, timeZone: timeZone)
    }

    func testMovingChartKeepsTheLabelsOfAFreshOne() {
        var labels = ChartXLabels()
        for step in 0...400 {
            let lower = Double(step % 90) / 100, range = lower...(lower + 0.02 + Double(step % 7) / 100)
            let format: ChartXFormat = step < 200 ? .day : .hour
            XCTAssertEqual(ticks(&labels, range, format: format),
                           ChartMath.horizontalTicks(x: x, plotWidth: 600, sideInset: 16, xFormat: format, stepInterval: 86_400, range: range), "step \(step)")
            XCTAssertLessThanOrEqual(labels.labels.count, ChartXLabels.limit)
        }
    }

    func testLabelsAreKeptWhileTheirStyleStays() {
        var labels = ChartXLabels()
        _ = ticks(&labels, 0...0.1)
        let first = labels.labels
        XCTAssertFalse(first.isEmpty)
        _ = ticks(&labels, 0.5...0.6)
        XCTAssertEqual(labels.labels.filter { first[$0.key] != nil }, first)
        for value in first.keys { labels.labels[value] = "kept" }
        XCTAssertEqual(Set(ticks(&labels, 0...0.1).map(\.label)), ["kept"])
    }

    func testAnotherFormatLocaleOrTimeZoneStartsOver() {
        let changes: [(inout ChartXLabels) -> [ChartXTick]] = [
            { self.ticks(&$0, 0.5...0.6, format: .hour) },
            { self.ticks(&$0, 0.5...0.6, locale: Locale(identifier: "hy_AM")) },
            { self.ticks(&$0, 0.5...0.6, timeZone: TimeZone(secondsFromGMT: 20_700)!) }
        ]
        for change in changes {
            var labels = ChartXLabels()
            _ = ticks(&labels, 0...0.1, locale: Locale(identifier: "en_US"), timeZone: TimeZone(secondsFromGMT: 0)!)
            let shown = change(&labels)
            XCTAssertEqual(Set(labels.labels.keys), Set(shown.map(\.x)))
        }
    }
}
