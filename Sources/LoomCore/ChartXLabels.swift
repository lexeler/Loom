import Foundation

public struct ChartXLabels {
    private struct Style: Equatable {
        let format: ChartXFormat
        let locale: Locale
        let timeZone: TimeZone
    }

    static let limit = 128
    private var style: Style?
    var labels: [Double: String] = [:]

    public init() {}

    public mutating func ticks(
        x: [Double], plotWidth: CGFloat, sideInset: CGFloat, xFormat: ChartXFormat, stepInterval: Double,
        range: ClosedRange<Double>, type: ChartType
    ) -> [ChartXTick] {
        ticks(x: x, plotWidth: plotWidth, sideInset: sideInset, xFormat: xFormat, stepInterval: stepInterval, range: range, type: type,
              locale: .current, timeZone: .current)
    }

    mutating func ticks(
        x: [Double], plotWidth: CGFloat, sideInset: CGFloat, xFormat: ChartXFormat, stepInterval: Double,
        range: ClosedRange<Double>, type: ChartType, locale: Locale, timeZone: TimeZone
    ) -> [ChartXTick] {
        let format = ChartMath.resolvedXFormat(xFormat, x: x, stepInterval: stepInterval)
        let next = Style(format: format, locale: locale, timeZone: timeZone)
        if next != style {
            style = next
            labels.removeAll(keepingCapacity: true)
        }
        var indices: [Int] = []
        ChartMath.horizontalTickIndices(x: x, plotWidth: plotWidth, sideInset: sideInset, format: format, stepInterval: stepInterval,
                                        range: range, type: type, into: &indices)
        return indices.map { ChartXTick(x: x[$0], index: $0, label: label(x[$0], format: format)) }
    }

    private mutating func label(_ value: Double, format: ChartXFormat) -> String {
        if let known = labels[value] { return known }
        if labels.count >= Self.limit { labels.removeAll(keepingCapacity: true) }
        let label = ChartMath.formatXLabel(value, format: format)
        labels[value] = label
        return label
    }
}
