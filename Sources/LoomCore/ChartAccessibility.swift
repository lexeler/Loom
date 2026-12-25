import Foundation

public struct ChartAccessibility: Equatable {
    public enum Period: CaseIterable {
        case shorter
        case longer
        case whole

        public var name: String {
            switch self {
            case .shorter: return "Shorter Period"
            case .longer: return "Longer Period"
            case .whole: return "Reset Range"
            }
        }

        public func range(from range: ClosedRange<Double>, minRange: Double) -> ClosedRange<Double> {
            let span: Double
            switch self {
            case .shorter: span = max(minRange, (range.upperBound - range.lowerBound) * 0.7)
            case .longer: span = min(1, (range.upperBound - range.lowerBound) / 0.7)
            case .whole: return 0...1
            }
            let middle = (range.lowerBound + range.upperBound) * 0.5
            let lower = max(0, min(1 - span, middle - span * 0.5))
            return lower...(lower + span)
        }
    }

    public enum Step: Equatable {
        case page(Int)
        case period(Period)
        case series(Int)
    }

    public static func previewSteps(zoomed: Bool, localized: (String) -> String?) -> [(name: String, step: Step)] {
        guard zoomed else { return Period.allCases.map { ($0.name, .period($0)) } }
        return [("Previous", -1), ("Next", 1)].map { fallback, offset in
            let key = "VoiceOver.Common.\(fallback)", text = localized(key) ?? key
            return (text == key ? fallback : text, .page(offset))
        }
    }

    public static func seriesSteps(_ series: [ChartSeries]) -> [(name: String, step: Step)] {
        series.enumerated().map { ($0.element.name, .series($0.offset)) }
    }

    public let label: String
    public let value: String

    public init(options: ChartOptions, type: ChartType, seriesCount: Int?) {
        label = options.title.isEmpty ? "Chart" : options.title
        if !options.error.isEmpty {
            value = options.error
        } else if options.loading {
            value = "Loading"
        } else if let seriesCount {
            value = "\(type.rawValue), \(seriesCount) series"
        } else {
            value = type.rawValue
        }
    }

    public init(range: ClosedRange<Double>) {
        let lower = Int((range.lowerBound * 100).rounded())
        let upper = Int((range.upperBound * 100).rounded())
        label = "Chart range"
        value = "\(lower)%–\(upper)%"
    }

    public init(names: [String]) {
        label = "Chart series"
        value = names.joined(separator: ", ")
    }

    public init(series: [ChartSeries], visible: [Bool]) {
        self.init(names: zip(series, visible).compactMap { $1 ? $0.name : nil })
    }
}
