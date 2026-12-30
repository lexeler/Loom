import Foundation

public struct ChartTooltip: Equatable {
    public enum Tone: Equatable {
        case series(Int)
        case text
    }

    public struct Row: Equatable {
        public let share: String
        public let label: String
        public let value: String
        public let tone: Tone
        public let currency: String

        init(share: String = "", label: String, value: String, tone: Tone, currency: String = "") {
            self.share = share
            self.label = label
            self.value = value
            self.tone = tone
            self.currency = currency
        }
    }

    public let title: String
    public let rows: [Row]
    public let showsArrow: Bool
    public let showsShares: Bool

    public init?(data: ChartData, type: ChartType, options: ChartOptions, visible: [Bool], zoomed: Bool, index: Int) {
        guard data.x.indices.contains(index) else { return nil }
        let rows = Self.rows(data: data, type: type, options: options, visible: visible, index: index)
        guard !rows.isEmpty else { return nil }
        let format = type == .step && !options.dualAxis
            ? ChartMath.resolvedXFormat(options.xFormat, x: data.x, stepInterval: data.stepInterval)
            : options.xFormat
        title = format == .timeOfDay
            ? ChartMath.formatXLabel(data.x[index], format: format)
            : ChartMath.formatDetailDate(data.x[index], zoomed: zoomed)
        self.rows = rows
        showsArrow = !zoomed && (options.zoomable || (type == .percent && options.zoomToPie))
        showsShares = type == .percent
    }

    public init?(data: ChartData, options: ChartOptions, zoomed: Bool, pieSeries index: Int, sum: Double) {
        guard data.series.indices.contains(index) else { return nil }
        title = ""
        rows = [Row(label: data.series[index].name, value: ChartMath.formatCurrencyDetail(sum, currency: options.currency),
                    tone: .series(index), currency: options.currency)]
        showsArrow = !zoomed && options.zoomable
        showsShares = false
    }

    private static func rows(data: ChartData, type: ChartType, options: ChartOptions, visible: [Bool], index: Int) -> [Row] {
        let strings = options.strings
        func sample(_ series: ChartSeries) -> Double {
            index < series.values.count ? series.values[index] : 0
        }
        if !options.currency.isEmpty, let first = data.series.first {
            let amount = sample(first)
            var rows = [Row(label: options.currency == "TON" ? strings.revenueTon : strings.revenueXtr,
                            value: ChartMath.formatCurrencyDetail(amount, currency: options.currency),
                            tone: .series(0), currency: options.currency)]
            if options.rate > 0 {
                rows.append(Row(label: strings.revenueUsd, value: ChartMath.formatUsd(amount, currency: options.currency, rate: options.rate), tone: .text))
            }
            return rows
        }
        let shown = data.series.indices.filter { $0 < visible.count && visible[$0] }
        let samples = shown.map { series in
            let value = sample(data.series[series])
            return (series: series, value: value, positive: value.isFinite && value > 0 ? value : 0)
        }
        let sum = samples.reduce(0.0) { $0 + $1.positive }
        let peak: Double
        let percentTotal: Double
        if type == .percent && !sum.isFinite {
            peak = samples.reduce(0.0) { max($0, $1.positive) }
            percentTotal = samples.reduce(0.0) { $0 + $1.positive / peak }
        } else {
            peak = 1
            percentTotal = sum
        }
        var rows = samples.map { series, value, positive in
            let share = type == .percent && percentTotal > 0 ? "\(Int((positive / peak / percentTotal * 100).rounded()))%" : ""
            return Row(share: share, label: data.series[series].name, value: ChartMath.formatDetailNumber(value), tone: .series(series))
        }
        if type == .stackedBars && shown.count > 1 {
            rows.append(Row(label: strings.total, value: ChartMath.formatDetailNumber(sum), tone: .text))
        }
        return rows
    }
}

public struct ChartTooltipLayout: Equatable {
    public static let rowHeight: CGFloat = 18
    public static let baseline: CGFloat = 13
    public static let currencyAdvance: CGFloat = 11
    private static let columnGap: CGFloat = 8

    public let size: CGSize
    public let cornerRadius: CGFloat
    public let titleX: CGFloat
    public let titleY: CGFloat
    public let arrowX: CGFloat
    public let labelX: CGFloat
    public let shareTrailing: CGFloat
    public let valueTrailing: CGFloat
    private let firstRowY: CGFloat

    public init(_ tooltip: ChartTooltip, glass: Bool, titleWidth: CGFloat, labelWidths: [CGFloat], valueWidths: [CGFloat]) {
        let side: CGFloat = glass ? 16 : 12
        let top: CGFloat = glass ? 10 : 8
        let shareColumn: CGFloat = tooltip.showsShares ? 45 : 0
        let header = tooltip.title.isEmpty && !tooltip.showsArrow ? 0 : Self.rowHeight
        let valueColumn = zip(tooltip.rows, valueWidths).map { $1 + ($0.currency.isEmpty ? 0 : Self.currencyAdvance) }.max() ?? 0
        let labelColumn = (labelWidths.max() ?? 0) + Self.columnGap
        let width = (2 * side + shareColumn + max(60, labelColumn, titleWidth) + valueColumn).rounded(.up)
        size = CGSize(width: width, height: top * 2 + header + CGFloat(tooltip.rows.count) * Self.rowHeight)
        cornerRadius = glass ? 14 : 5
        titleX = side
        titleY = top
        arrowX = width - side - 4
        labelX = side + shareColumn
        shareTrailing = side + 31
        valueTrailing = width - side
        firstRowY = top + header
    }

    public static func originX(anchor: CGFloat, width: CGFloat, containerWidth: CGFloat) -> CGFloat {
        let margin: CGFloat = 8
        return max(0, anchor < width + margin ? min(anchor + margin, containerWidth - width) : anchor - width - margin)
    }
}
