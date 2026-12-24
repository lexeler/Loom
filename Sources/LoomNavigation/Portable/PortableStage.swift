#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomGeometry

package extension LoomHost {
    var stageOpacity: Float {
        get { hostView.map { Float($0.alphaValue) } ?? 1 }
        set { hostView?.alphaValue = CGFloat(newValue) }
    }

    var isPlaced: Bool { hostView?.superview != nil }

    func moveOnStage(to origin: CGPoint) { frame.origin = origin }
}

public final class LoomNavigationStage: LoomHostView {
    public var swipeBackUsesDistanceThreshold = false
    private static var leaving: [ObjectIdentifier: Int] = [:]
    private static var departures = 0

    func attach(_ host: LoomHost) {
        if let view = host.hostView { addSubview(view) }
    }

    func insert(_ host: LoomHost, above: Bool, relativeTo other: LoomHost?) {
        guard let view = host.hostView else { return }
        addSubview(view, positioned: above ? .above : .below, relativeTo: other?.hostView)
    }

    public func prepareTransition(to incoming: LoomHost, from outgoing: LoomHost, isPush: Bool, updateHeaders: () -> Void) -> () -> Void {
        insert(incoming, above: isPush, relativeTo: outgoing.hostView?.superview === self ? outgoing : nil)
        updateHeaders()
        return {}
    }

    func keepHeader(_ header: LoomHost) -> () -> Void {
        guard let view = header.hostView else { return {} }
        let returns = Self.leaving.removeValue(forKey: ObjectIdentifier(view)) != nil
        if view.superview !== self { addSubview(view) }
        return { if returns { view.stopSliding() } }
    }

    func underlay(in page: LoomHost) -> LoomHostLayer? { nil }

    public static func dismissHeader(_ view: LoomHost, height: CGFloat, animated: Bool) {
        let motion = headerMotion
        guard animated, motion.duration > 0, let header = view.hostView,
              let travel = LoomHeaderRows.dismissal(top: view.frame.minY, height: height) else {
            view.removeFromSuperview()
            return
        }
        header.frame.origin.y -= travel
        departures += 1
        let turn = departures, id = ObjectIdentifier(header)
        leaving[id] = turn
        header.slide(from: CGPoint(x: 0, y: travel), LoomAnimationTiming(kind: motion.timing.kind, duration: motion.duration, delay: 0)) { [weak header] _ in
            guard leaving[id] == turn else { return }
            leaving[id] = nil
            header?.removeFromSuperview()
        }
    }

    public func setPageFrame(_ frame: CGRect, for page: LoomHost, animated: Bool) {
        guard let page = page.hostView else { return }
        switch LoomPageFrameChange.step(from: page.frame, to: frame, animated: animated, hasLayer: true) {
        case .keep:
            return
        case .place:
            page.stopSliding()
            page.frame = frame
        case .animate:
            let shown = page.shownFrame
            page.frame = frame
            let change = LoomPageFrameChange(shownY: shown.minY, shownBounds: page.bounds, placedY: frame.minY, placedBounds: page.bounds)
            guard let y = change.slidesFrom else { return }
            let motion = Self.headerMotion
            page.slide(from: CGPoint(x: shown.minX - frame.minX, y: y - frame.minY), LoomAnimationTiming(kind: motion.timing.kind, duration: motion.duration, delay: 0), completion: nil)
        }
    }

    public static func move(_ host: LoomHost, to x: CGFloat, duration: TimeInterval, animated: Bool = true, curve: LoomStageCurve? = nil, timing: LoomStageTiming? = nil, completion: ((Bool) -> Void)? = nil) {
        guard x.isFinite, let view = host.hostView else {
            completion?(false)
            return
        }
        let change = LoomStageChange(from: Double(view.frame.minX), to: Double(x), running: view.isSliding, shown: Double(view.shownFrame.minX), duration: duration, animated: animated)
        if case .stop = change { view.stopSliding() }
        view.frame.origin.x = x
        guard case let .run(plan) = change else {
            completion?(true)
            return
        }
        view.slide(from: CGPoint(x: CGFloat(plan.from - plan.to), y: 0), animation(plan.duration, curve, timing), completion: completion)
    }

    public static func fade(_ host: LoomHost, to value: Float, duration: TimeInterval, animated: Bool = true, curve: LoomStageCurve? = nil, timing: LoomStageTiming? = nil) {
        guard value.isFinite, let view = host.hostView else { return }
        let target = min(1, max(0, value))
        switch LoomStageChange(from: Double(view.alphaValue), to: Double(target), running: view.isFading,
                               shown: view.shownOpacity, duration: duration, animated: animated) {
        case let .run(plan):
            view.fade(from: plan.from, to: plan.to, animation(plan.duration, curve, timing), completion: nil)
        case .keep where animated && view.alphaValue == CGFloat(target):
            break
        case .stop, .keep:
            view.alphaValue = CGFloat(target)
        }
    }

    private static func animation(_ duration: TimeInterval, _ curve: LoomStageCurve?, _ timing: LoomStageTiming?) -> LoomAnimationTiming {
        LoomAnimationTiming(kind: timing?.kind ?? curve?.kind ?? LoomStageTiming.navigation(duration: duration), duration: duration, delay: 0)
    }
}

public extension ContainedViewLayoutTransition {
    func updateFrame(view: LoomHost, frame: CGRect, completion: ((Bool) -> Void)? = nil) {
        guard let view = view.hostView, case let .run(completesWithSize) = LoomViewChange.frame(view.frame, to: frame, animated: isAnimated) else {
            if view.frame != frame { view.frame = frame }
            completion?(true)
            return
        }
        let shown = view.shownFrame
        view.frame = frame
        guard shown.origin != frame.origin else {
            completion?(true)
            return
        }
        view.slide(from: CGPoint(x: shown.minX - frame.minX, y: shown.minY - frame.minY), LoomAnimationTiming(kind: timingFunction.kind, duration: duration, delay: 0),
                   completion: completesWithSize ? nil : completion)
        if completesWithSize { completion?(true) }
    }
}
#endif
