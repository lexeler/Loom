import Foundation
import LoomGeometry

public enum LoomGPUIFlatScenePlan {
    public static let wholeTolerance: CGFloat = 0.001

    public static func canDrawFill(ellipse: Bool, width: CGFloat, height: CGFloat) -> Bool {
        !ellipse || width == height
    }

    public static func clampedRadius(requested: CGFloat, width: CGFloat, height: CGFloat, ellipse: Bool) -> Float {
        let limit = min(width, height) / 2
        return Float(ellipse ? limit : max(0, min(requested, limit)))
    }

    public static func strokeRadius(requested: CGFloat, width: CGFloat, height: CGFloat, strokeWidth: CGFloat) -> Float {
        let inner = min(requested, min(width, height) / 2 - strokeWidth / 2)
        return Float(inner > 0 ? inner + strokeWidth / 2 : 0)
    }

    public static func isWhole(minX: CGFloat, minY: CGFloat, width: CGFloat, height: CGFloat, scale: CGFloat) -> Bool {
        [minX, minY, width, height].allSatisfy { abs(($0 * scale).rounded() - $0 * scale) < wholeTolerance }
    }

    public static func alignedDrawBounds(minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat, scale: CGFloat) -> (left: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) {
        let left = (minX * scale).rounded(.down) / scale
        let top = (minY * scale).rounded(.down) / scale
        let width = (maxX * scale).rounded(.up) / scale - left
        let height = (maxY * scale).rounded(.up) / scale - top
        return (left, top, width, height)
    }

    static func canCacheDrawnFill(_ rect: CGRect, scale: CGFloat) -> Bool {
        guard scale > 0, !rect.isEmpty,
              let width = Int(exactly: ceil(rect.maxX * scale) - floor(rect.minX * scale)),
              let height = Int(exactly: ceil(rect.maxY * scale) - floor(rect.minY * scale)) else { return false }
        return LoomBitmapPlan(width: width, height: height)?.reusesSurface == true
    }

    public static func shouldIncludeGroup(opacity: Double) -> Bool {
        opacity > 0
    }
}
