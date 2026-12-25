import Foundation
import LoomCore

private final class LoomSlotMask: CAGradientLayer {}

public enum LoomSlotSurface {
    public static func apply(_ element: Element, to view: LoomHost) {
        guard let layer = view.hostLayer else { return }
        let plan = LoomSlotSurfacePlan(element.style)
        let selected = plan.corners.map { CACornerMask(rawValue: $0.mask) } ?? LoomCornerRadii.all
        if layer.maskedCorners != selected { layer.maskedCorners = selected }
        if layer.cornerRadius != plan.cornerRadius { layer.cornerRadius = plan.cornerRadius }
        if layer.masksToBounds != plan.masksToBounds { layer.masksToBounds = plan.masksToBounds }
        layer.loomContinuousCorners = plan.continuousCorners
        guard let content = view.childHosts.first?.hostLayer else { return }
        guard let fade = plan.fade else {
            if content.mask is LoomSlotMask { content.mask = nil }
            return
        }
        LoomLayerTransaction.still { apply(fade, to: content) }
    }

    private static func apply(_ fade: LoomSlotFade, to content: CALayer) {
        let gradient: LoomSlotMask
        if let current = content.mask as? LoomSlotMask {
            gradient = current
        } else {
            gradient = LoomSlotMask()
            gradient.colors = LoomSlotFade.strengths.map { CGColor(gray: 0, alpha: CGFloat($0)) }
            content.mask = gradient
        }
        let frame = CGRect(origin: .zero, size: content.bounds.size)
        if gradient.frame != frame { gradient.frame = frame }
        let locations = fade.locations.map { NSNumber(value: $0) }
        switch fade.step(from: gradient.locations?.map(\.doubleValue), shown: gradient.presentation()?.locations?.map(\.doubleValue)) {
        case .stay: return
        case .place: break
        case let .move(from, curve): gradient.add(curve.animation(keyPath: "locations", from: from.map { NSNumber(value: $0) }, to: locations), forKey: "locations")
        }
        gradient.locations = locations
    }
}
