import Foundation

public struct ChartPointerState {
    public enum HoverUpdate: Equatable {
        case unchanged
        case cleared
        case cartesian(redrawsBars: Bool)
        case pie(ChartMotion.PieHover)
    }

    public private(set) var index: Int?
    public private(set) var pieSlice: Int?

    public init() {}

    public var isOnChart: Bool { index != nil || pieSlice != nil }

    @discardableResult
    public mutating func clear() -> Bool {
        let hadHover = isOnChart
        index = nil
        pieSlice = nil
        return hadHover
    }

    @discardableResult
    public mutating func move(at point: CGPoint?, plotRect: CGRect, type: ChartType, data: ChartData, options: ChartOptions,
                       pieSlices: [ChartPieSlice], presentedRange: ClosedRange<Double>?,
                       effectiveRange: @autoclosure () -> ClosedRange<Double>) -> HoverUpdate {
        guard let point, ChartHoverState.canHover(options: options, data: data) else {
            return clear() ? .cleared : .unchanged
        }
        if type == .pie {
            guard let hover = Self.pieHover(at: point, plotRect: plotRect, slices: pieSlices, current: pieSlice) else {
                return .unchanged
            }
            pieSlice = hover.slice
            index = nil
            return .pie(hover)
        }
        guard let hit = ChartHoverState.cartesian(at: point, plotRect: plotRect, type: type) else {
            return clear() ? .cleared : .unchanged
        }
        let displayed = hit.redrawsBars ? nil : presentedRange
        let next = hit.index(data: data, range: displayed ?? effectiveRange(),
                             stepMidpointOffset: hit.redrawsBars || type == .step && options.dualAxis,
                             leadingInterval: type.usesTrailingBuckets ? data.stepInterval : 0)
        guard next != index else { return .unchanged }
        index = next
        pieSlice = nil
        return .cartesian(redrawsBars: hit.redrawsBars)
    }

    public static func click(at point: CGPoint, zoomOutButton: CGRect, options: ChartOptions, showsPie: Bool,
                      tooltipFrame: @autoclosure () -> CGRect?, data: ChartData, type: ChartType,
                      hoverIndex: (_ refreshHover: Bool) -> Int?) -> ChartClick {
        guard ChartHoverState.canHover(options: options, data: data) else { return .none }
        let buttonAction = ChartClick.onZoomOutButton(at: point, button: zoomOutButton, options: options, showsPie: showsPie)
        guard buttonAction == .none else { return buttonAction }
        let overTooltip = tooltipFrame()?.contains(point) ?? false
        return ChartClick.onPlot(index: hoverIndex(!overTooltip), data: data, type: type, options: options)
    }

    private static func pieHover(at point: CGPoint, plotRect: CGRect, slices: [ChartPieSlice], current: Int?) -> ChartMotion.PieHover? {
        let pie = ChartPieLayout(size: plotRect.size)
        let local = CGPoint(x: point.x - plotRect.minX, y: point.y - plotRect.minY)
        let slice = ChartMath.hitTestPie(point: local, center: pie.center, radius: pie.radius, slices: slices)
        return slice == current ? nil : ChartMotion.PieHover(sliceCount: slices.count, slice: slice)
    }
}
