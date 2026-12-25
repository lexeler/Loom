import Foundation

public struct ChartPreviewState {
    public private(set) var data: ChartData = .empty
    public private(set) var chartType: ChartType = .line
    public private(set) var options = ChartOptions()
    public private(set) var range: ClosedRange<Double> = 0.0...1.0
    public private(set) var visibleMask: [Bool] = []
    private var interactiveVisibleOverride: [String]?
    private var selection = ChartRangeSelection()
    private var configuredRange: Value = .null
    public private(set) var pieData: ChartData?
    private var drag: ChartPreviewInteraction.Drag?
    public var isPieZoomed: Bool { pieData != nil }
    public var isPaged: Bool { isPieZoomed || options.paged }

    public init() {}

    public mutating func configure(data nextData: ChartData, type nextType: ChartType, options nextOptions: ChartOptions,
                            range value: Value, visible: Value) -> Bool {
        let changedData = nextData != data || nextType != chartType
        if changedData {
            pieData = nil
            drag = nil
        }
        if nextData.series.map(\.id) != data.series.map(\.id) {
            interactiveVisibleOverride = nil
        }
        self.data = nextData
        self.chartType = nextType
        self.options = nextOptions
        configuredRange = value
        selection.configure(ChartRange.parse(configuredRange, minRange: options.minRange), zoomed: options.zoomed, changedData: changedData)
        if !isPieZoomed {
            range = selection.range
        }
        if let overrideIds = interactiveVisibleOverride, visible == .null {
            applyInteractiveVisible(overrideIds)
        } else {
            self.visibleMask = ChartVisibility.parse(visible, series: nextData.series)
        }
        return changedData
    }

    public mutating func updateRange(_ value: Value) -> Bool {
        guard value != configuredRange else { return false }
        configuredRange = value
        selection.configure(ChartRange.parse(value, minRange: options.minRange), zoomed: options.zoomed, changedData: false)
        guard !isPieZoomed, range != selection.range else { return false }
        range = selection.range
        return true
    }

    public mutating func applyInteractiveVisible(_ ids: [String]) {
        interactiveVisibleOverride = ids
        visibleMask = ChartVisibility.parse(.list(ids.map { .string($0) }), series: data.series)
    }

    public mutating func beginPieZoom(data: ChartData, range: ClosedRange<Double>) {
        pieData = data
        self.range = range
    }

    public mutating func endPieZoom() {
        pieData = nil
        range = selection.range
    }

    public mutating func setInteractiveRange(_ range: ClosedRange<Double>) {
        self.range = range
        if !isPieZoomed { selection.select(range) }
    }

    public mutating func selectAdjacentPage(_ offset: Int) -> ClosedRange<Double>? {
        guard let pieData, let next = ChartPreviewInteraction.adjacentPage(of: range, offset: offset, count: pieData.count) else { return nil }
        setInteractiveRange(next)
        return next
    }

    public mutating func take(_ step: ChartAccessibility.Step) -> ClosedRange<Double>? {
        switch step {
        case let .page(offset):
            return selectAdjacentPage(offset)
        case let .period(period):
            let next = period.range(from: range, minRange: options.minRange)
            setInteractiveRange(next)
            return next
        case .series:
            return nil
        }
    }

    public mutating func beginDrag(at x: CGFloat, in area: CGRect, clicks: Int) -> ClosedRange<Double>? {
        guard let start = ChartPreviewInteraction.begin(at: x, in: area, range: range, clicks: clicks, paged: isPaged, pageCount: pieData?.count) else { return nil }
        drag = start.drag
        if let next = start.range { setInteractiveRange(next) }
        return start.range
    }

    public mutating func continueDrag(to x: CGFloat, in area: CGRect) -> ClosedRange<Double>? {
        guard let drag, let next = ChartPreviewInteraction.continueDrag(drag, to: x, in: area, range: range, minRange: options.minRange, pageCount: pieData?.count) else { return nil }
        setInteractiveRange(next)
        return next
    }

    public mutating func endDrag() { drag = nil }

    public func plotStep<Space: Equatable>(replacing key: inout ChartPreviewPlotKey<Space>?, size: CGSize, scale: CGFloat, space: Space,
                                          themeIdentity: Int) -> ChartPreviewPlotStep {
        ChartPreviewPlotStep(replacing: &key, data: pieData ?? data, type: chartType, options: options, visibleMask: visibleMask,
                             isPieZoomed: isPieZoomed, size: size, scale: scale, space: space, themeIdentity: themeIdentity)
    }

    public func cursor(at point: CGPoint, in area: CGRect) -> String? {
        guard area.contains(point) else { return nil }
        return ChartPreviewInteraction.hit(at: point.x, in: area, range: range, paged: isPaged).cursor
    }
}
