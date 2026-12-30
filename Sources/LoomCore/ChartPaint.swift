import Foundation
import LoomGeometry

public enum ChartAxisLine {
    case grid
    case barGrid
    case baseline
}

extension ChartColors {
    public subscript(line: ChartAxisLine) -> ChartTint {
        switch line {
        case .grid: return gridLine
        case .barGrid: return barGridLine
        case .baseline: return baseLine
        }
    }
}

public struct ChartAxisLabelLayout: Equatable {
    public static let padding: CGFloat = 2
    public let size: CGSize
    public let textX: CGFloat
    public let iconOrigin: CGPoint

    public init(textSize: CGSize, hasIcon: Bool) {
        let lead: CGFloat = hasIcon ? 11 : 0
        size = CGSize(width: ceil(textSize.width + lead + Self.padding), height: ceil(textSize.height + Self.padding))
        textX = lead + 0.5
        iconOrigin = CGPoint(x: 0.5, y: (size.height - 8) * 0.5)
    }
}
