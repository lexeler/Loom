import Foundation
import LoomCore

enum TextRasterOutset {
    static let standard = CGSize(width: 2, height: 3)

    static func fitting(height: CGFloat, lines: some Sequence<(metrics: LoomLineMetrics, baseline: CGFloat)>, figures: [LoomBackgroundFigure] = []) -> CGSize {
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
    var rects: [CGRect] {
        switch self {
        case let .rounded(rect, _), let .pill(rect): return [rect]
        case let .block(rects): return rects
        }
    }
}
