import Foundation
import LoomGeometry

public enum LoomNativeContainerPlan {
    public static func mirrorScale(scaleX: CGFloat, scaleY: CGFloat) -> CGPoint {
        CGPoint(x: scaleX < 0 ? -1 : 1, y: scaleY < 0 ? -1 : 1)
    }

    public static func shouldAnimateCornerRadius(current: CGFloat, next: CGFloat, animated: Bool, animationDuration: Double) -> Bool {
        current != next && animated && animationDuration > 0
    }
}
