import Foundation

public struct ChartInteractionState {
    public private(set) var data = ChartData.empty
    public private(set) var chartType = ChartType.line
    public private(set) var options = ChartOptions()
    public private(set) var visibleMask: [Bool] = []
    public private(set) var pieZoom: ChartPieZoom?
    public private(set) var pointer = ChartPointerState()
    public private(set) var pieSlices: [ChartPieSlice] = []
    public package(set) var motion = ChartMotion()
    public private(set) var scaleHeight: CGFloat = 0
    private var hasRendered = false
    private var scales: ChartScales?
    private var leftTicks: [ChartYTick] = []
    private var rightTicks: [ChartYTick] = []
    private var selection = ChartRangeSelection()
    private var configuredRange = Value.null
    private var pickedSeries: [String]?
    public private(set) var restsAt: CGPoint?
    private var looksAgain = false

    public init() {}

    public var isZoomed: Bool { LoomChartLayerPlan.isEffectivelyZoomed(optionsZoomed: options.zoomed, hasPieZoom: pieZoom != nil) }
    public var type: ChartType {
        LoomChartLayerPlan.effectiveType(hasPieZoom: pieZoom != nil, isGlassFill: options.style == .glassFill, chartType: chartType)
    }
    public var range: ClosedRange<Double> { motion.range ?? targetRange }
    public var viewport: ChartPlotViewport {
        ChartPlotViewport(range: range, left: motion.left, right: motion.right, leftTicks: leftTicks, rightTicks: rightTicks)
    }
    public var targetRange: ClosedRange<Double> { pieZoom?.range ?? selection.range }
    package var pieHover: ChartMotion.PieHover? {
        type == .pie ? ChartMotion.PieHover(sliceCount: pieSlices.count, slice: pointer.pieSlice) : nil
    }

    public func animates(reduceMotion: @autoclosure () -> Bool) -> Bool {
        ChartInteractiveModel.animates(options, rendered: hasRendered, reduceMotion: reduceMotion())
    }

    public mutating func prepare(data nextData: ChartData, type nextType: ChartType, options nextOptions: ChartOptions,
                          reduceMotion: @autoclosure () -> Bool) -> ChartInteractiveModel {
        let change = ChartInteractiveModel(data: data, type: chartType, options: options, nextData: nextData, nextType: nextType,
                                           nextOptions: nextOptions, rendered: hasRendered, reduceMotion: reduceMotion(), overrideIDs: &pickedSeries)
        if change.changedData {
            pieZoom = nil
            looksAgain = restsAt != nil
        }
        return change
    }

    public mutating func configure(_ change: ChartInteractiveModel, data nextData: ChartData, type nextType: ChartType, options nextOptions: ChartOptions,
                            range value: Value, visible: Value) {
        let previous = range
        configuredRange = value
        selection.configure(ChartRange.parse(value, minRange: nextOptions.minRange), zoomed: nextOptions.zoomed, changedData: change.changedData)
        data = nextData
        chartType = nextType
        options = nextOptions
        visibleMask = ChartInteractiveModel.visibility(visible, overrideIDs: pickedSeries, series: nextData.series)
        change.configureMotion(&motion, previous: previous, target: targetRange, pie: pieZoom != nil)
    }

    package mutating func updateRange(_ value: Value, reduceMotion: @autoclosure () -> Bool) -> Bool? {
        let previous = range
        guard ChartInteractiveModel.updateRange(value, configured: &configuredRange, previous: previous, selection: &selection,
                                                options: options, pie: pieZoom != nil) else { return nil }
        looksAgain = restsAt != nil
        let animate = animates(reduceMotion: reduceMotion())
        if animate { motion.startRange(from: previous) }
        return animate
    }

    public mutating func select(_ range: ClosedRange<Double>, dragging: Bool, reduceMotion: @autoclosure () -> Bool) -> ChartInteractiveModel.RangeChange? {
        let change = ChartInteractiveModel.applyInteractiveRange(range, target: targetRange, motion: &motion, pieZoom: &pieZoom, selection: &selection,
                                                                 dragging: dragging, type: type, rendered: hasRendered, options: options, reduceMotion: reduceMotion())
        if change != nil { looksAgain = restsAt != nil }
        return change
    }

    public mutating func pick(_ series: [String]) {
        visibleMask = ChartInteractiveModel.applyInteractiveVisible(series, overrideIDs: &pickedSeries, series: data.series)
    }

    public mutating func showPie(_ zoom: ChartPieZoom?) {
        if zoom != nil { motion.clearRange() }
        pieZoom = zoom
        _ = clearHover()
    }

    public mutating func hover(at point: CGPoint?, plotRect: CGRect, presentedRange: ClosedRange<Double>?) -> ChartPointerState.HoverUpdate {
        restsAt = point
        looksAgain = point != nil && !ChartHoverState.canHover(options: options, data: data)
        let shown = range
        return pointer.move(at: point, plotRect: plotRect, type: type, data: data, options: options, pieSlices: pieSlices,
                            presentedRange: presentedRange, effectiveRange: shown)
    }

    public mutating func clearHover() -> Bool {
        looksAgain = restsAt != nil
        return pointer.clear()
    }

    public mutating func lookAgain(plotRect: CGRect, presentedRange: ClosedRange<Double>?) -> ChartPointerState.HoverUpdate? {
        guard looksAgain, let point = restsAt else { return nil }
        return hover(at: point, plotRect: plotRect, presentedRange: presentedRange)
    }

    package mutating func popSlice(_ hover: ChartMotion.PieHover, reduceMotion: @autoclosure () -> Bool) -> Bool {
        if ChartPieHoverPolicy.shouldTick(animated: options.animated, reduceMotion: reduceMotion()) { return true }
        motion.snapPie(to: hover)
        return false
    }

    public mutating func aim(plotHeight: CGFloat, animate: Bool, syncWeights: Bool = true) -> Bool {
        if syncWeights { motion.aimWeights(visible: visibleMask) }
        scaleHeight = plotHeight
        let next = ChartScales(data: data, type: type, options: options, visible: visibleMask, weights: motion.targetWeights,
                               range: targetRange, plotHeight: plotHeight)
        if next != scales {
            scales = next
            leftTicks = next.leftTicks
            rightTicks = next.rightTicks
        }
        motion.aimScales(left: next.left.range, right: next.right?.range)
        switch ChartMotionTickPolicy.sync(animate: animate, hasRenderedOnce: hasRendered, isMoving: isMoving) {
        case .settle: motion.settle()
        case .startTicking: return true
        case .snap: settle()
        }
        return false
    }

    public var isMoving: Bool { motion.isMoving(toward: targetRange, pie: pieHover) }

    public mutating func advance(by elapsed: Double) {
        motion.advance(by: elapsed, toward: targetRange, pie: pieHover)
    }

    public mutating func settle() { motion.settle(pie: pieHover) }

    public mutating func cutPie() -> [ChartPieSlice] {
        pieSlices = ChartPiePlot.slices(data: data, zoom: pieZoom, visible: visibleMask, weights: motion.weights, range: range)
        motion.fitPie(to: ChartMotion.PieHover(sliceCount: pieSlices.count, slice: pointer.pieSlice))
        return pieSlices
    }

    public mutating func dropPie() { pieSlices = [] }

    public mutating func markRendered() { hasRendered = true }
}
