import Foundation

public struct ChartInteractiveModel {
    public let changedData: Bool
    public let reveal: Bool
    public let animate: Bool

    public static func animates(_ options: ChartOptions, rendered: Bool, reduceMotion: @autoclosure () -> Bool) -> Bool {
        rendered && options.animated && !reduceMotion()
    }

    public init(data: ChartData, type: ChartType, options: ChartOptions, nextData: ChartData, nextType: ChartType,
         nextOptions: ChartOptions, rendered: Bool, reduceMotion: @autoclosure () -> Bool, overrideIDs: inout [String]?) {
        changedData = nextData != data || nextType != type
        reveal = options.loading && !nextOptions.loading && nextOptions.error.isEmpty
        animate = Self.animates(nextOptions, rendered: rendered, reduceMotion: reduceMotion())
        if changedData && nextData.series.map(\.id) != data.series.map(\.id) {
            overrideIDs = nil
        }
    }

    public func configureMotion(_ motion: inout ChartMotion, previous: ClosedRange<Double>, target: ClosedRange<Double>, pie: Bool) {
        if animate && !changedData && !pie && previous != target {
            motion.startRange(from: previous)
        } else if changedData || !animate {
            motion.clearRange()
        }
    }

    public static func updateRange(_ value: Value, configured: inout Value, previous: ClosedRange<Double>, selection: inout ChartRangeSelection,
                            options: ChartOptions, pie: Bool) -> Bool {
        guard value != configured else { return false }
        configured = value
        selection.configure(ChartRange.parse(value, minRange: options.minRange), zoomed: options.zoomed, changedData: false)
        return !pie && previous != selection.range
    }

    public struct RangeChange {
        public let clearHover: Bool
        public let dragPlot: Bool
        public let animate: Bool
    }

    public static func applyInteractiveRange(_ range: ClosedRange<Double>, target: ClosedRange<Double>, motion: inout ChartMotion,
                                      pieZoom: inout ChartPieZoom?, selection: inout ChartRangeSelection, dragging: Bool,
                                      type: ChartType, rendered: Bool, options: ChartOptions, reduceMotion: @autoclosure () -> Bool) -> RangeChange? {
        guard range != target || motion.range != nil else { return nil }
        motion.clearRange()
        if pieZoom != nil {
            pieZoom?.range = range
        } else {
            selection.select(range)
        }
        let dragPlot = dragging && type != .pie && rendered && !options.loading && options.error.isEmpty
        return RangeChange(clearHover: pieZoom != nil, dragPlot: dragPlot, animate: !dragPlot && animates(options, rendered: rendered, reduceMotion: reduceMotion()))
    }

    public static func applyInteractiveVisible(_ ids: [String], overrideIDs: inout [String]?, series: [ChartSeries]) -> [Bool] {
        overrideIDs = ids
        return visibility(.null, overrideIDs: ids, series: series)
    }

    public static func visibility(_ value: Value, overrideIDs: [String]?, series: [ChartSeries]) -> [Bool] {
        if let overrideIDs, value == .null {
            return ChartVisibility.parse(.list(overrideIDs.map { .string($0) }), series: series)
        }
        return ChartVisibility.parse(value, series: series)
    }
}
