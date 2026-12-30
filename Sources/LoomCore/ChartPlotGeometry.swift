import CLoomBridge
import Foundation
import LoomBridge
import LoomGeometry

public struct ChartPlotInput: Equatable {
    public let data: ChartData
    public let type: ChartType
    public let size: CGSize
    public let scale: CGFloat
    public let range: ClosedRange<Double>
    public let left: ClosedRange<Double>
    public let right: ClosedRange<Double>?
    public let weights: [Double]
    public var hoveredIndex: Int? = nil
    public var preview = false

    public init(data: ChartData, type: ChartType, size: CGSize, scale: CGFloat, range: ClosedRange<Double>,
                 left: ClosedRange<Double>, right: ClosedRange<Double>?, weights: [Double],
                 hoveredIndex: Int? = nil, preview: Bool = false) {
        self.data = data
        self.type = type
        self.size = size
        self.scale = scale
        self.range = range
        self.left = left
        self.right = right
        self.weights = weights
        self.hoveredIndex = hoveredIndex
        self.preview = preview
    }
}

private protocol ChartSpot {
    static var zero: Self { get }
    var origin: CGPoint { get }
    static func plot(_ layout: LoomBridgeObject?, _ input: ChartPlotInput, _ frame: LoomChartFrame, _ sheet: inout [Self]) -> UInt32
    static func next(_ layout: LoomBridgeObject?, _ input: ChartPlotInput, _ spots: inout [Self]) -> LoomChartPoint
}

extension CGPoint: ChartSpot {
    fileprivate var origin: CGPoint { self }

    fileprivate static func plot(_ layout: LoomBridgeObject?, _ input: ChartPlotInput, _ frame: LoomChartFrame, _ sheet: inout [Self]) -> UInt32 {
        withExtendedLifetime(input.data.kept) { loom_charts_plot(layout?.id ?? 0, $0.id, frame, input.weights, input.weights.count, &sheet, sheet.count * 16) }
    }

    fileprivate static func next(_ layout: LoomBridgeObject?, _ input: ChartPlotInput, _ spots: inout [Self]) -> LoomChartPoint {
        loom_charts_next(layout?.id ?? 0, input.weights, input.weights.count, &spots, spots.count * 16)
    }
}

extension CGRect: ChartSpot {
    fileprivate static func plot(_ layout: LoomBridgeObject?, _ input: ChartPlotInput, _ frame: LoomChartFrame, _ sheet: inout [Self]) -> UInt32 {
        withExtendedLifetime(input.data.kept) { loom_charts_plot(layout?.id ?? 0, $0.id, frame, input.weights, input.weights.count, &sheet, sheet.count * 32) }
    }

    fileprivate static func next(_ layout: LoomBridgeObject?, _ input: ChartPlotInput, _ spots: inout [Self]) -> LoomChartPoint {
        loom_charts_next(layout?.id ?? 0, input.weights, input.weights.count, &spots, spots.count * 32)
    }
}
