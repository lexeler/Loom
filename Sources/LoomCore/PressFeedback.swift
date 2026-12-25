import Foundation
import LoomGeometry

public enum LoomPressAnswer<Layer> {
    case none
    case scaleHost(Layer)
    case scale(Layer)
    case dim
}

public enum LoomPressScaling {
    case none
    case switchedOff
    case animated
}

public enum LoomPressFeedback {
    public static let spring = (mass: 5.0, stiffness: 900.0, damping: 88.0)
    public static let springDuration = 0.3
    public static let springCurve = LoomSpringCurve(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping, settlingIn: springDuration)

    private static let shareInsideUndrawnView: Float = 0.6

    public static func applies(to e: Element) -> Bool {
        switch e.kind {
        case .toggle, .slider, .stepSlider, .segments, .chart, .chartPreview, .chartLegend: return false
        default: return true
        }
    }

    public static func recolors(_ e: Element, byDefault: @autoclosure () -> Bool) -> Bool {
        e.style.pressColor != nil || e.style.hoverColor != nil || byDefault()
    }

    public static func scales(_ e: Element) -> Bool {
        e.style.pressScale != 1 && LoomGlassTouchPlan.target(e) == nil
    }

    public static func dims(_ e: Element, recolored: Bool, hasDefaultFeedback: @autoclosure () -> Bool) -> Bool {
        !recolored && !hasDefaultFeedback() && e.style.ripple == nil && e.style.pressOpacity < 1
    }

    public static func fadeDuration(pressed: Bool) -> Double { pressed ? 0.05 : 0.2 }

    public static func scaling(of e: Element, pressed: Bool, allowed: Bool) -> LoomPressScaling {
        guard e.style.pressScale != 1 else { return .none }
        return pressed && !allowed ? .switchedOff : .animated
    }

    public static func releasesAfterActivation(_ e: Element, allowed: Bool, scalesHost: Bool) -> Bool {
        allowed && scalesHost && e.style.pressScale != 1
    }

    public static func answer<Layer: AnyObject>(to e: Element, pressed: Bool, recolored: Bool, hasDefaultFeedback: @autoclosure () -> Bool,
                                                allowsScaling: Bool, host: @autoclosure () -> Layer?) -> LoomPressAnswer<Layer> {
        guard LoomGlassTouchPlan.target(e) == nil else { return .none }
        switch scaling(of: e, pressed: pressed, allowed: allowsScaling) {
        case .none:
            break
        case .switchedOff:
            return .none
        case .animated:
            if let host = host() { return .scaleHost(host) }
            if let layer = e.renderObject as? Layer { return .scale(layer) }
        }
        return dims(e, recolored: recolored, hasDefaultFeedback: hasDefaultFeedback()) ? .dim : .none
    }

    public static func dim<Layer: AnyObject>(_ e: Element, pressed: Bool, fade: (Layer, Float, Double) -> Void) {
        dim(e, to: Float(e.style.pressOpacity), pressed: pressed, fade: fade)
    }

    private static func dim<Layer: AnyObject>(_ e: Element, to share: Float, pressed: Bool, fade: (Layer, Float, Double) -> Void) {
        guard let layer = e.renderObject as? Layer else {
            for child in e.children { dim(child, to: shareInsideUndrawnView, pressed: pressed, fade: fade) }
            return
        }
        let opacity = Float(e.style.opacity)
        fade(layer, pressed ? opacity * share : opacity, fadeDuration(pressed: pressed))
    }
}

public struct LoomPressScale {
    public let from: CGFloat
    public let to: CGFloat

    public init?(_ scale: CGFloat, pressed: Bool, isDown: Bool, current: CGFloat? = nil, still: Bool = false) {
        guard pressed != isDown else { return nil }
        to = pressed ? scale : 1
        from = still ? to : pressed ? current ?? 1 : scale
    }

    public func transforms(size: CGSize, anchor: CGPoint, backingScale: CGFloat) -> (from: LoomTransform3D, to: LoomTransform3D) {
        let pivot = PixelPivot(size: size, scale: backingScale).point
        let x = pivot.x - size.width * anchor.x, y = pivot.y - size.height * anchor.y
        func transform(_ scale: CGFloat) -> LoomTransform3D {
            LoomTransform3D(affine: LoomTransform(a: scale, b: 0, c: 0, d: scale, tx: x * (1 - scale), ty: y * (1 - scale)))
        }
        return (transform(from), transform(to))
    }
}
