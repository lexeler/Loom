import Foundation

public enum LoomTextOutset {
    public static let standard = CGSize(width: 2, height: 3)

    @inlinable
    public static func fitting(height: CGFloat, lines: some Sequence<(metrics: LoomLineMetrics, baseline: CGFloat)>, figures: [LoomBackgroundFigure] = []) -> CGSize {
        var overhang = standard.height
        for (metrics, baseline) in lines {
            overhang = max(overhang, metrics.ascent - baseline, baseline + metrics.descent - height)
        }
        for rect in figures.flatMap(\.rects) {
            overhang = max(overhang, -rect.minY, rect.maxY - height)
        }
        return CGSize(width: standard.width, height: overhang.rounded(.up))
    }
}

extension LoomBackgroundFigure {
    public var rects: [CGRect] {
        switch self {
        case let .rounded(rect, _), let .pill(rect): return [rect]
        case let .block(rects): return rects
        }
    }
}
