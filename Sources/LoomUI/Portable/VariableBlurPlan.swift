import Foundation
import LoomCore
import LoomGeometry

enum LoomVariableBlurPlan {
    static func pixelDimensions(maskHeight: CGFloat, scale: CGFloat) -> (width: Int, height: Int) {
        let width = scale.isFinite ? Int(max(1, min(16384, scale.rounded(.up)))) : 1
        let height = maskHeight.isFinite && scale.isFinite ? Int(max(1, min(16384, (maskHeight * scale).rounded(.up)))) : 1
        return (width, height)
    }

    static func backdropScale(captureDensity: CGFloat, scale: CGFloat) -> CGFloat {
        min(1, captureDensity / max(1, scale))
    }

    static func clampedEdgeSize(requested: CGFloat, height: CGFloat) -> CGFloat {
        min(height, max(1, requested))
    }

    static func clampedRadius(requested: CGFloat, limit: CGFloat) -> CGFloat {
        max(0, min(limit, requested))
    }

    static func isVariableBlur(material: String?) -> Bool {
        material == "variableBlur"
    }

    static func isTopFade(fade: String?) -> Bool {
        fade == "top"
    }

    static func shouldAnimateBounds(hasCurve: Bool, currentSize: CGSize) -> Bool {
        hasCurve && currentSize != .zero
    }
}

struct LoomDisplacementPlan: Equatable {
    let amount: CGFloat
    let blur: CGFloat

    init?(_ backdrop: Value, limit: CGFloat) {
        guard case let .record(fields) = backdrop, fields["material"]?.text == "displacement" else { return nil }
        amount = max(0, min(256, CGFloat(fields["displacement"]?.asFiniteDouble ?? 0)))
        blur = max(0, min(limit, CGFloat(fields["blur"]?.asFiniteDouble ?? 0)))
    }
}
