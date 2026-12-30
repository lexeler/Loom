import Foundation
import LoomGeometry

public enum ChartPreviewLayout {
    private static let sideInset: CGFloat = 16
    private static let verticalInset: CGFloat = 1

    public static func previewRect(in bounds: CGRect) -> CGRect {
        CGRect(
            x: sideInset,
            y: verticalInset,
            width: max(1, bounds.width - sideInset * 2),
            height: max(1, bounds.height - verticalInset * 2)
        )
    }

    public static func cornerRadius(style: ChartVisualStyle) -> CGFloat {
        style.isGlass ? 9 : 6
    }
}

public struct ChartHeaderLayout {
    public static let height: CGFloat = 40
    public static let buttonHeight: CGFloat = 26
    public let options: ChartOptions

    public init(options: ChartOptions) {
        self.options = options
    }

    public func title(data: ChartData, range: ClosedRange<Double>, type: ChartType, pieDay: @autoclosure () -> Double?) -> String {
        if !options.title.isEmpty { return options.title }
        if let day = pieDay() { return ChartMath.formatDayTitle(day) }
        return ChartMath.formatRangeTitle(x: data.x, range: range, xFormat: options.xFormat,
                                          stepInterval: data.stepInterval, type: type, dualAxis: options.dualAxis)
    }

    public static func titleFrame(width: CGFloat, size: CGSize) -> CGRect {
        let x = floor((width - size.width) * 0.5)
        let y = floor((height - size.height) * 0.5) - 1
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    public var zoomLabel: String { "‹ " + options.strings.zoomOut }
    public var glass: Bool { options.style.isGlass }
    public var borderWidth: CGFloat { glass ? 1 : 0 }

    public static func zoomFrames(size: CGSize) -> (button: CGRect, label: CGRect) {
        let pad: CGFloat = 10
        let button = CGRect(x: 12, y: floor((height - buttonHeight) * 0.5), width: size.width + pad * 2, height: buttonHeight)
        let label = CGRect(origin: CGPoint(x: pad, y: floor((buttonHeight - size.height) * 0.5)), size: size)
        return (button, label)
    }
}

public struct ChartHoverState {
    public static let sideInset: CGFloat = 16
    public let normalizedX: Double
    public let redrawsBars: Bool

    public static func plotRect(in bounds: CGRect, header: Bool) -> CGRect {
        let top: CGFloat = header ? ChartHeaderLayout.height : 12
        return CGRect(x: sideInset, y: top, width: max(1, bounds.width - sideInset * 2),
                      height: max(1, bounds.height - top - 35))
    }

    public static func canHover(options: ChartOptions, data: ChartData) -> Bool {
        options.stage == .plot && !data.isEmpty
    }

    public static func cartesian(at point: CGPoint, plotRect pr: CGRect, type: ChartType) -> ChartHoverState? {
        guard pr.insetBy(dx: -8, dy: 0).contains(point) else { return nil }
        let normX = pr.width > 0 ? Double((point.x - pr.minX) / pr.width) : 0
        return ChartHoverState(normalizedX: normX, redrawsBars: type.isBar)
    }

    public func index(data: ChartData, range: ClosedRange<Double>, stepMidpointOffset: Bool, leadingInterval: Double) -> Int? {
        ChartMath.hitTestCartesian(x: data.x, range: range, normalizedX: normalizedX, stepInterval: data.stepInterval,
                                   stepMidpointOffset: stepMidpointOffset, leadingInterval: leadingInterval)?.index
    }
}
