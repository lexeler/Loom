import Foundation

extension ChartVisibility {
}

extension ChartLegendLayout {
    public static func hit(at point: CGPoint, frames: [CGRect]) -> Int? {
        frames.firstIndex { $0.contains(point) }
    }
}
