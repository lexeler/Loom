import Foundation
import LoomCore
@_exported import enum LoomCore.ChartLegendChipLayout

struct TooltipKey<Space: Equatable>: Equatable {
    let index: Int
    let pieSum: Double
    let type: ChartType
    let zoomed: Bool
    let options: ChartOptions
    let visibleMask: [Bool]
    let themeIdentity: Int
    let scale: CGFloat
    let space: Space

    func update<Image>(replacing previous: inout Self?, data: ChartData,
                       draw: (ChartTooltip, CGFloat, Space) -> Image?, present: (Image?) -> Void) {
        guard self != previous else { return }
        guard let content = ChartHoverOverlay.tooltipText(data: data, type: type, options: options, visibleMask: visibleMask,
                                                         zoomed: zoomed, index: index, pieSum: pieSum) else {
            previous = self
            present(nil)
            return
        }
        let image = draw(content, scale, space)
        previous = image == nil ? nil : self
        present(image)
    }
}

struct ChartPlotKey: Equatable {
    let size: CGSize
    let scale: CGFloat
    let type: ChartType
    let dualAxis: Bool
    let style: ChartVisualStyle
    let rangeLo: Double
    let rangeHi: Double
    let yLeftLo: Double
    let yLeftHi: Double
    let yRightLo: Double
    let yRightHi: Double
    let weightsStamp: UInt64
    let piePopStamp: UInt64
    let hoveredBarIndex: Int
    let themeIdentity: Int
    let dataCount: Int
    let seriesCount: Int

    static func quantizedStamp(_ values: [Double]) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for value in values {
            let quantized = UInt64(bitPattern: Int64((value * 1000).rounded()))
            hash = (hash ^ quantized) &* 0x100000001b3
        }
        return hash
    }

    init(
        size: CGSize,
        scale: CGFloat,
        type: ChartType,
        dualAxis: Bool,
        style: ChartVisualStyle,
        range: ClosedRange<Double>,
        left: ClosedRange<Double>,
        right: ClosedRange<Double>?,
        weights: [Double],
        piePopStamp: UInt64 = 0,
        hoveredIndex: Int?,
        themeIdentity: Int,
        dataCount: Int,
        seriesCount: Int
    ) {
        self.size = size
        self.scale = scale
        self.type = type
        self.dualAxis = dualAxis
        self.style = style
        self.rangeLo = range.lowerBound
        self.rangeHi = range.upperBound
        self.yLeftLo = (left.lowerBound * 1000).rounded()
        self.yLeftHi = (left.upperBound * 1000).rounded()
        self.yRightLo = ((right?.lowerBound ?? 0) * 1000).rounded()
        self.yRightHi = ((right?.upperBound ?? 0) * 1000).rounded()
        self.weightsStamp = Self.quantizedStamp(weights)
        self.piePopStamp = piePopStamp
        self.hoveredBarIndex = ChartPlotPresentationPlan.hoveredBarIndex(type: type, hoveredIndex: hoveredIndex) ?? -1
        self.themeIdentity = themeIdentity
        self.dataCount = dataCount
        self.seriesCount = seriesCount
    }
}

struct ChartPlotPresentationPlan {
    enum StrokeStyle: Equatable {
        case rounded
        case step
    }

    static let strokeWidth = ChartSeriesPaint.lineWidth
    static let areaTopAlpha = CGFloat(ChartSeriesPaint.fillAlpha)

    let drawing: ChartPlotInput
    let frame: CGRect
    let hasArea: Bool
    let hasHighlight: Bool
    let strokeStyle: StrokeStyle

    static func hoveredBarIndex(type: ChartType, hoveredIndex: Int?) -> Int? {
        type == .bars || type == .stackedBars ? hoveredIndex : nil
    }

    init(drawing: ChartPlotInput) {
        self.drawing = drawing
        self.frame = CGRect(origin: .zero, size: drawing.size)
        self.hasArea = drawing.type == .area
        self.hasHighlight = drawing.hoveredIndex != nil
        self.strokeStyle = drawing.type == .step ? .step : .rounded
    }

    init(
        data: ChartData,
        type: ChartType,
        size: CGSize,
        scale: CGFloat,
        viewport: ChartPlotViewport,
        weights: [Double],
        hoveredIndex: Int?
    ) {
        self.init(drawing: ChartPlotInput(
            data: data,
            type: type,
            size: size,
            scale: scale,
            range: viewport.range,
            left: viewport.left,
            right: viewport.right,
            weights: weights,
            hoveredIndex: Self.hoveredBarIndex(type: type, hoveredIndex: hoveredIndex)
        ))
    }

    func seriesOpacity(forSeries index: Int) -> Float {
        Float(paint(forSeries: index).opacity)
    }

    func areaOpacity(forSeries index: Int) -> Float {
        Float(paint(forSeries: index).fillOpacity ?? 0)
    }

    private func paint(forSeries index: Int) -> ChartSeriesPaint {
        ChartSeriesPaint(type: drawing.type, weight: drawing.weights[index], highlighting: hasHighlight)
    }

    func visibleAreaCount(pathCount: Int) -> Int {
        hasArea ? pathCount : 0
    }

    func visibleHighlightCount(pathCount: Int) -> Int {
        hasHighlight ? pathCount : 0
    }
}

struct ChartPlotRequest {
    let plan: ChartPlotPresentationPlan
    let rect: CGRect
    let viewport: ChartPlotViewport

    var drawing: ChartPlotInput { plan.drawing }
}

struct ChartPlotRenderJob {
    let epoch: UInt64
    let request: ChartPlotRequest
}

struct ChartPlotState {
    private(set) var plotEpoch: UInt64 = 0
    private(set) var renderingPlotEpoch: UInt64?
    private(set) var pendingPlot: ChartPlotRequest?
    private(set) var presentedViewport: ChartPlotViewport?

    var isRendering: Bool { renderingPlotEpoch != nil }
    var isRenderingCurrentEpoch: Bool { renderingPlotEpoch == plotEpoch }

    mutating func invalidatePlot() {
        plotEpoch &+= 1
        pendingPlot = nil
        presentedViewport = nil
    }

    mutating func queue(_ request: ChartPlotRequest) {
        pendingPlot = request
    }

    mutating func beginRender() -> ChartPlotRenderJob? {
        guard renderingPlotEpoch == nil, let request = pendingPlot else { return nil }
        pendingPlot = nil
        let epoch = plotEpoch
        renderingPlotEpoch = epoch
        return ChartPlotRenderJob(epoch: epoch, request: request)
    }

    @discardableResult
    mutating func finishRender(epoch: UInt64) -> Bool {
        guard renderingPlotEpoch == epoch else { return false }
        renderingPlotEpoch = nil
        return epoch == plotEpoch
    }

    mutating func markPresented(_ viewport: ChartPlotViewport) {
        presentedViewport = viewport
    }
}
