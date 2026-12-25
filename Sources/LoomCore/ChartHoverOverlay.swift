import Foundation

public struct ChartHoverOverlay: Equatable {
    public let crosshair: CGRect?
    public let bullets: [ChartPlotOverlay.Bullet]
    public let tooltip: ChartTooltipTarget?

    init(data: ChartData, type: ChartType, dualAxis: Bool, visibleMask: [Bool], hoveredIndex: Int?, hoveredSlice: Int?, slices: [ChartPieSlice], plotRect: CGRect, viewport: ChartPlotViewport) {
        if type == .pie {
            crosshair = nil
            bullets = []
            tooltip = ChartTooltipTarget(slice: hoveredSlice, in: slices, plotRect: plotRect)
            return
        }
        let overlay = ChartPlotOverlay(data: data, type: type, dualAxis: dualAxis, visibleMask: visibleMask, hoveredIndex: hoveredIndex, plotRect: plotRect, viewport: viewport)
        crosshair = overlay?.crosshairFrame
        bullets = overlay?.bullets ?? []
        tooltip = overlay.map { ChartTooltipTarget($0, plotRect: plotRect) }
    }

    public static func tooltipText(data: ChartData, type: ChartType, options: ChartOptions, visibleMask: [Bool], zoomed: Bool, index: Int, pieSum: Double) -> ChartTooltip? {
        type == .pie
            ? ChartTooltip(data: data, options: options, zoomed: zoomed, pieSeries: index, sum: pieSum)
            : ChartTooltip(data: data, type: type, options: options, visible: visibleMask, zoomed: zoomed, index: index)
    }
}

public struct ChartTooltipTarget: Equatable {
    public let index: Int
    public let pieSum: Double
    let anchorX: CGFloat

    init?(slice: Int?, in slices: [ChartPieSlice], plotRect: CGRect) {
        guard let slice, slices.indices.contains(slice) else { return nil }
        index = slices[slice].seriesIndex
        pieSum = slices[slice].sum
        anchorX = plotRect.width / 4
    }

    init(_ overlay: ChartPlotOverlay, plotRect: CGRect) {
        index = overlay.hoveredIndex
        pieSum = 0
        anchorX = plotRect.minX + overlay.x
    }

    public func frame(size: CGSize, plotRect: CGRect, containerWidth: CGFloat, scale: CGFloat) -> CGRect {
        let x = ChartTooltipLayout.originX(anchor: anchorX, width: size.width, containerWidth: containerWidth)
        return CGRect(x: floor(x * scale) / scale, y: plotRect.minY + 5, width: size.width, height: size.height)
    }
}

extension ChartInteractionState {
    public func overlay(plotRect: CGRect, viewport shown: ChartPlotViewport? = nil) -> ChartHoverOverlay? {
        guard pointer.isOnChart else { return nil }
        return ChartHoverOverlay(data: data, type: type, dualAxis: options.dualAxis, visibleMask: visibleMask, hoveredIndex: pointer.index,
                                 hoveredSlice: pointer.pieSlice, slices: pieSlices, plotRect: plotRect, viewport: shown ?? viewport)
    }
}
