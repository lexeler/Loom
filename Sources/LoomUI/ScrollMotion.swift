import Foundation
import LoomCore

extension LoomView {
    public static let scrollTiming = LoomTiming.bezier(0.5, 1.0 + 0.4 / 3.0, 1, 1)

    public func scroll(_ e: Element, toOffset y: CGFloat, animated: Bool, duration: Double = 0.35, timing explicitTiming: LoomTiming? = nil, completion: ((Bool) -> Void)? = nil) {
        let maxY = LoomScrollNavigationPlan.maxOffset(contentHeight: e.contentSize.height, viewportHeight: e.frame.height)
        let target = LoomScrollNavigationPlan.clampedTarget(y, maxOffset: maxY)
        if LoomScrollNavigationPlan.shouldIgnoreUnanimatedOverscroll(animated: animated, overscrollY: e.overscrollY, currentOffset: e.scrollOffset.y, target: target, maxOffset: maxY) {
            completion?(true)
            return
        }
        releaseHeldPositionForNavigation(e)
        layerScroll?.reset(e)
        let old = e.scrollOffset.y
        func finish(after interval: Double) {
            guard let completion else { return }
            scheduleScrollCompletion(interval) { [weak e] in
                completion(e.map { LoomScrollNavigationPlan.isSettled($0.scrollOffset.y, target: target) } ?? false)
            }
        }
        if animated, duration > 0, target == old, let flight = scrollFlight(of: e) {
            finish(after: flight.remaining)
            return
        }
        guard animated, duration > 0, let layer = e.renderObject as? ScrollLayer, target != old else {
            if let layer = e.renderObject as? ScrollLayer,
               LoomScrollMotionPlan.shouldCancelActiveNavigation(animated: animated, duration: duration, hasActiveNavigation: layer.activeNavigation != nil) {
                layer.cancelReveal()
                layer.dropResiduals()
            }
            moveScroll(e, by: target - old)
            completion?(true)
            return
        }
        let viewport = e.frame.height
        let presented = old + layer.residualOffsetY()
        let plan = LoomScrollNavigationPlan.plan(
            oldOffset: old,
            presentedOffset: presented,
            target: target,
            viewportHeight: viewport,
            maxOffset: maxY,
            replacing: layer.activeNavigation != nil,
            contentPositionY: layer.content.position.y,
            duration: duration,
            now: layer.localTime
        )
        if plan.resetsResiduals {
            layer.cancelReveal()
            layer.dropResiduals()
        }
        layer.extendTrail(plan.trailFrom, target, until: plan.trailUntil)
        navigateScroll(e, by: target - old)
        let far = plan.resolvedAfterSettle(presentedOffset: presented, settledOffset: e.scrollOffset.y, viewportHeight: viewport)
        if plan.settleMayNear && far {
            layer.cancelReveal()
            layer.dropResiduals()
            layer.extendTrail(plan.farFrom, target, until: layer.localTime + duration + LoomScrollNavigationPlan.trailPadding)
        }
        installScrollFlight(layer, bottom: plan.isBottomTarget, target: e.scrollOffset.y, from: plan.startPosition(far: far),
                            to: -target, duration: duration, timing: explicitTiming)
        finish(after: duration)
    }

    func installScrollFlight(_ layer: ScrollLayer, bottom: Bool, target: CGFloat, from: CGFloat, to: CGFloat,
                             duration: Double, timing: LoomTiming?, deadline: TimeInterval? = nil) {
        let displacement = LoomScrollNavigationPlan.displacement(from: from, to: to, contentsScale: layer.contentsScale)
        let now = layer.localTime
        let remaining = LoomScrollNavigationPlan.remainingDuration(deadline: deadline, now: now, fallbackDuration: duration)
        guard LoomScrollMotionPlan.shouldInstallFlight(displacement: displacement, remaining: remaining) else { return }
        layer.installFlight(from: displacement, at: now, duration: remaining, timing: timing, screenRate: LoomScrollMotionPlan.resolvedScreenRate(screenRate), bottom: bottom, target: target)
        if !rowPinFollowers.isEmpty { notePinnedRowsGlide() }
    }

    public func scrollFlight(of e: Element) -> (from: CGFloat, remaining: Double)? {
        guard let layer = e.renderObject as? ScrollLayer, let flight = layer.activeNavigation else { return nil }
        return (e.scrollOffset.y + layer.residualOffsetY(), LoomScrollNavigationPlan.flightRemaining(end: flight.end, now: layer.localTime))
    }

    public func restingScrollOffset(of e: Element) -> CGFloat { e.scrollOffset.y }

    func catchNavigation(_ e: Element) {
        guard (e.renderObject as? ScrollLayer)?.activeNavigation != nil else { return }
        scrollByUser(e, by: 0)
    }

    func visibleOffsetY(_ e: Element) -> CGFloat {
        guard let layer = e.renderObject as? ScrollLayer else { return e.scrollOffset.y }
        return LoomScrollMotionPlan.resolvedVisibleOffsetY(scrollOffsetY: e.scrollOffset.y, hasActiveNavigation: layer.activeNavigation != nil, residualOffsetY: layer.residualOffsetY())
    }

    public func visualScrollOffset(of e: Element) -> CGPoint {
        guard let layer = e.renderObject as? ScrollLayer else { return e.scrollOffset }
        if layer.activeNavigation != nil {
            return CGPoint(x: e.scrollOffset.x, y: e.scrollOffset.y + layer.residualOffsetY())
        }
        let position = layer.content.presentation()?.position ?? layer.content.position
        return CGPoint(x: -position.x, y: -position.y)
    }

    @discardableResult
    public func addScrollObserver(strips: Bool = false, _ observer: @escaping (Element) -> Void) -> Int {
        LoomScrollObserverRegistry.add(nextId: &nextScrollObserver, observers: &scrollObservers, strips: strips, observer: observer)
    }

    public func removeScrollObserver(_ id: Int) {
        LoomScrollObserverRegistry.remove(id: id, from: &scrollObservers)
    }
}
