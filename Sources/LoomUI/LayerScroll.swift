import CLoomBridge
import Foundation
import LoomCore

final class LoomLayerScrollMotion {
    final class State {
        weak var element: Element?
        var live = false, liveEnd: DispatchWorkItem?
        init(_ e: Element) { element = e }
    }

    struct Pending { weak var element: Element?; var dy: CGFloat }

    static let idleHold: TimeInterval = 0.1, gestureHold: TimeInterval = 0.5
    static let rateHoldKey = "loom.gesture.rate", rateHoldSpan: TimeInterval = 1
    static var holdsGestureRate = ProcessInfo.processInfo.environment["LOOM_GESTURE_RATE"] != "0"

    private(set) weak var view: LoomView?
    private var states: [ObjectIdentifier: State] = [:]
    private var stopFrames: (() -> Void)?, framesPrimed = false, tracking = false
    private weak var rateHold: ScrollLayer?, hovered: ScrollLayer?
    private var rateHoldEnd: TimeInterval = 0, lastDirectStep: TimeInterval = 0
    weak var latched: Element?
    private var knobDrag: (element: Element, grabFraction: CGFloat)?
    private let hold = LoomScrollerHold()
    private weak var hovered: ScrollLayer?
    var pending: Pending?, gliding = false, lastInput: TimeInterval = 0
    private var lastTouch: TimeInterval = 0
    let glide = LoomLayerGlide()
    var trackpad: LoomTrackpad?
    weak var trackpadElement: Element?, touchedScroll: Element?, movedUnderPointer: Element?
    var trackpadGestureEnded = false, trackpadDirty = false
    private weak var wheeled: Element?
    private var wheelEnd: DispatchWorkItem?
    var scheduleLiveEndWork: (Double, DispatchWorkItem) -> Void = {
        DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1)
    }

    init(view: LoomView) { self.view = view }

    deinit {
        stopFrames?()
        releaseGestureRate()
        for s in states.values { s.liveEnd?.cancel() }
        wheelEnd?.cancel()
    }

    var isMoving: Bool { stopFrames != nil }
    var holdsRate: Bool { rateHold?.holdsRate == true }
    private var framesTicking: Bool { stopFrames != nil && framesPrimed }

    var course: (scroll: Element, path: LoomScrollCourse)? {
        if loomRustControls {
            let mode = loom_glide_course(glide.owned, glideTime, glide.plan?.finish ?? 0, tracking, trackpadGestureEnded, lastTouch, LoomLayerScrolling.liveEndDelay)
            if mode == 1, let e = glide.element, let plan = glide.plan { return (e, .glide(plan)) }
            guard mode == 2, let e = trackpadElement, let velocity = trackpad?.releaseVelocity else { return nil }
            return (e, .drag(from: e.scrollPosition, velocity: CGFloat(velocity)))
        }
        if glide.owned, let e = glide.element, let plan = glide.plan { return glideTime < plan.finish ? (e, .glide(plan)) : nil }
        guard tracking, !trackpadGestureEnded, let e = trackpadElement, let velocity = trackpad?.releaseVelocity,
              glideTime - lastTouch < LoomLayerScrolling.liveEndDelay else { return nil }
        return (e, .drag(from: e.scrollOffset.y, velocity: CGFloat(velocity)))
    }

    func state(_ e: Element) -> State {
        let id = ObjectIdentifier(e)
        if let state = states[id], state.element === e { return state }
        let state = State(e); states[id] = state
        return state
    }

    func track(_ e: Element) -> LoomScrollStretch.Track { .init(e, bounces: view.map { $0.scrollElasticity != .none } ?? false) }

    func wheel(_ event: LoomInputEvent, at p: CGPoint, scrolling target: Element?) -> Bool {
        defer { refreshHover() }
        if LoomGlideTrace.enabled { traceInput(event) }
        let policy = loomRustControls ? loom_wheel_policy(UInt64(event.eventPhase.rawValue), UInt64(event.eventMomentum.rawValue),
            event.hasPreciseScrollingDeltas, view?.canDeferToFrames == true, defersGestureStart) : nil
        if policy?.clearTouch ?? (event.eventPhase.isEmpty && event.eventMomentum.isEmpty) { touchedScroll = nil }
        if absorbSystemMomentum(event, policy) { return true }
        let gesture = policy?.gesture ?? (event.hasPreciseScrollingDeltas && !event.eventPhase.isEmpty)
        if loomRustControls ? loom_wheel_catch(gesture, glide.owned) : !gesture && glide.owned { stopGlide(touching: false, reason: "wheel") }
        func step() -> Bool { gesture ? gestureStep(event, policy, at: p, scrolling: target) : wheelStep(event, at: p, scrolling: target) }
        if policy?.deferred ?? deferredToFrames(event) { return step() }
        var handled = false
        let clock = view?.frameClock, started = clock?.paces == true ? LoomHostClock.now : 0
        LoomFrameCommit.frame(bracket: event.scrollingDeltaY != 0) { handled = step() }
        if started > 0 { clock?.noteWork(LoomHostClock.now - started) }
        return handled
    }

    private func deferredToFrames(_ event: LoomInputEvent) -> Bool {
        guard let view else { return false }
        let steady = event.eventPhase.isEmpty || event.eventPhase == .changed || (event.eventPhase == .began && event.hasPreciseScrollingDeltas && defersGestureStart)
        return steady && view.canDeferToFrames
    }

    private var defersGestureStart: Bool { loomRustControls ? loom_wheel_defer(Self.holdsGestureRate, framesTicking) : Self.holdsGestureRate && framesTicking }

    private func wheelStep(_ event: LoomInputEvent, at p: CGPoint, scrolling target: Element?) -> Bool {
        guard let view else { return false }
        latched = target ?? view.layerScrollTarget(at: p)
        guard let e = latched, e.rendered else { return false }
        view.catchNavigation(e)
        let dy = LoomLayerScrolling.wheelDistance(event)
        lastInput = LoomHostClock.now
        if view.rustScrollSurface && loomRustControls {
            let batch = loom_wheel_batch(Double(pending?.dy ?? 0), pending?.element === e, dy, view.canDeferToFrames, e.scrollPosition, e.maxScrollOffset)
            if batch.wait {
                if batch.flush { flush() }
                pending = Pending(element: e, dy: batch.amount)
                startFrames()
            } else {
                flushBlended()
                if batch.step { scrollByWheel(batch.amount, on: e) }
            }
            return true
        }
        if view.canDeferToFrames {
            if let p = pending, p.element === e {
                let queued = p.dy
                if loomRustControls ? loom_wheel_reversed(queued, dy) : ((queued < 0 && dy > 0) || (queued > 0 && dy < 0)) {
                    let residual = view.rustScrollSurface ? 0 : (e.renderObject as? ScrollLayer)?.residualOffsetY() ?? 0
                    let shown = e.scrollOffset.y + residual, maximum = e.maxScrollOffset
                    if loomRustControls { pending?.dy = CGFloat(loom_wheel_queue(queued, dy, shown, maximum)) }
                    else {
                        let offset = min(max(0, shown), maximum)
                        pending?.dy = min(max(queued, -offset), maximum - offset) + dy
                    }
                } else { pending?.dy = queued + dy }
            } else {
                flush()
                pending = Pending(element: e, dy: dy)
            }
            startFrames()
            return true
        }
        flushBlended()
        if dy != 0 { scrollByWheel(dy, on: e) }
        return true
    }

    private func gestureStep(_ event: LoomInputEvent, _ policy: LoomWheelPolicy?, at p: CGPoint, scrolling target: Element?) -> Bool {
        guard let view else { return false }
        let phase = event.eventPhase, lifted = policy?.lifted ?? (phase.contains(.ended) || phase.contains(.cancelled))
        let touchDown = policy?.touchDown ?? (phase.contains(.mayBegin) || phase.contains(.began))
        let began = policy?.began ?? phase.contains(.began)
        if lifted { touchedScroll = nil }
        let bouncing = view.scrollElasticity != .none
        if touchDown { latched = target ?? view.layerScrollTarget(at: p, bouncing: bouncing) }
        guard let e = latched ?? target ?? view.layerScrollTarget(at: p, bouncing: bouncing), e.rendered, e.frame.height > 0 else { return false }
        let motion = policy.map { loom_wheel_motion($0, trackpad != nil && trackpadElement === e, trackpadGestureEnded,
            $0.deferChange && stepsDirectly, view.canDeferToFrames, LoomLayerScrollMotion.holdsGestureRate, tracking, gliding, framesPrimed) }
        if motion?.acquire ?? (touchDown && !lifted) { view.catchNavigation(e); touchedScroll = e; holdGestureRate(e) }
        if glide.owned { stopGlide(touching: true, reason: "gesture phase=\(phase.rawValue)") }
        let s = state(e), sample = event.loomTrackpadSample
        (lastInput, lastTouch) = (LoomHostClock.now, glideTime)
        if policy?.mayBegin ?? phase.contains(.mayBegin) {
            beginTrackpad(e, sample)
            if motion?.prime ?? (LoomLayerScrollMotion.holdsGestureRate && view.canDeferToFrames) {
                tracking = true; startFrames()
            }
            return true
        }
        if motion?.reset ?? (began || trackpad == nil || trackpadElement !== e || trackpadGestureEnded) { beginTrackpad(e, sample) }
        else { trackpad?.receive(sample) }
        if began { tracking = true; beginLive(s, e) }
        if motion?.waits ?? ((phase == .began && view.canDeferToFrames && defersGestureStart) || (phase == .changed && view.canDeferToFrames && !stepsDirectly)) {
            trackpadDirty = true; startFrames()
            return true
        }
        synchronizeTrackpad(e)
        if motion?.release ?? lifted {
            tracking = false; releaseGestureRate()
            releaseTrackpad(e, s)
        }
        if motion?.frames ?? ((tracking || gliding) && view.canDeferToFrames) { startFrames() }
        if motion?.mark ?? (tracking && !framesPrimed) { lastDirectStep = LoomHostClock.now }
        return true
    }

    private var stepsDirectly: Bool {
        guard !framesPrimed, pending == nil, !trackpadDirty, let clock = view?.frameClock else { return false }
        if loomRustControls { return loom_wheel_direct(clock.framePeriod, Double(clock.rateDivisor), LoomHostClock.now - lastDirectStep) }
        let native = clock.framePeriod > 0 ? clock.framePeriod / Double(max(1, clock.rateDivisor)) : 1.0 / 120
        return LoomHostClock.now - lastDirectStep >= native * 0.75
    }

    private var pendingStep: (element: Element, offset: CGFloat, dy: CGFloat?)? {
        if view?.rustScrollSurface == true { return nil }
        if let p = pending, let e = p.element { return (e, e.scrollOffset.y, p.dy) }
        if trackpadDirty, let e = trackpadElement { return (e, e.scrollOffset.y, nil) }
        return nil
    }

    private func flushBlended() {
        let paced = pendingStep
        flush()
        if let paced { blendPacedStep(paced.element, from: paced.offset, by: paced.dy) }
    }

    func flush() {
        synchronizeDeferredTrackpad()
        guard let p = pending else { return }
        pending = nil
        guard let e = p.element, loomRustControls ? loom_wheel_flush(e.rendered, p.dy) : (e.rendered && p.dy != 0) else { return }
        scrollByWheel(p.dy, on: e)
    }

    private func scrollByWheel(_ dy: CGFloat, on e: Element) {
        guard let view else { return }
        if loomRustControls {
            let motion = loom_wheel_move(e.scrollPosition, e.maxScrollOffset, dy)
            if motion.settle { place(e, motion.start, force: true) }
            if motion.report { reportWheel(e) }
        } else {
            if e.overscrollY != 0 { place(e, e.clampedScrollOffset(e.scrollOffset.y), force: true) }
            if e.clampedScrollOffset(e.scrollOffset.y + dy) != e.scrollOffset.y { reportWheel(e) }
        }
        view.scrollMotionStep = true
        view.scrollByUser(e, by: dy)
        view.scrollMotionStep = false
        movedUnderPointer = e
        if !view.rustScrollSurface { (e.renderObject as? ScrollLayer)?.flashIndicator() }
    }

    private func reportWheel(_ e: Element) {
        guard let view else { return }
        let plan = loomRustControls ? loom_wheel_activity(0, state(e).live, view.handlesLiveScroll, wheeled === e, LoomView.wheelRest) : nil
        guard plan?.schedule ?? (view.handlesLiveScroll && !state(e).live) else { return }
        if plan?.notify ?? (wheeled !== e) {
            endWheel(); wheeled = e
            view.notifyLiveScroll(e, started: true, gesture: false)
        }
        wheelEnd?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.endWheel() }
        wheelEnd = work
        scheduleLiveEndWork(plan?.delay ?? LoomView.wheelRest, work)
    }

    private func endWheel() {
        wheelEnd?.cancel()
        guard let e = wheeled else { return }
        wheeled = nil; view?.notifyLiveScroll(e, started: false, gesture: false)
    }

    func place(_ e: Element, _ y: CGFloat, force: Bool = false) {
        guard let view else { return }
        let maxY = e.maxScrollOffset
        if loomRustControls {
            let placement = loom_wheel_place(e.scrollPosition, maxY, y, force)
            guard placement != 0 else { return }
            if placement == 2 { e.elasticOffsets = true }
        } else {
            if (y < 0 || y > maxY), !e.elasticOffsets { e.elasticOffsets = true }
            guard y != e.scrollOffset.y || force else { return }
        }
        view.releaseHeldPositionForNavigation(e)
        e.settleScroll(at: y)
        view.scrollMotionStep = true
        view.applyScroll(e)
        view.scrollMotionStep = false
    }

    func startFrames() {
        guard stopFrames == nil, let view else { return }
        framesPrimed = false
        stopFrames = view.loomScrollFrames { [weak self] dt in self?.tick(dt) }
    }

    func tick(_ dt: Double) {
        framesPrimed = true
        let active = loomRustControls ? loom_wheel_frame(pending != nil, trackpadDirty, glide.wantsFrame) : (pending != nil || trackpadDirty || glide.wantsFrame)
        LoomFrameCommit.tick(active: active) { tickStep(dt) }
    }

    private func refreshHover() {
        guard let e = movedUnderPointer else { return }
        movedUnderPointer = nil; view?.refreshHover(scrolled: e)
    }

    private func tickStep(_ dt: Double) {
        defer { refreshHover() }
        let paced = pendingStep, traced = LoomGlideTrace.enabled, began = traced ? LoomHostClock.now : 0
        flush()
        let flushed = traced ? LoomHostClock.now : 0
        for (id, s) in states where s.element == nil { s.liveEnd?.cancel(); states[id] = nil }
        let reaped = traced ? LoomHostClock.now : 0, active = tickGlide(), glided = traced ? LoomHostClock.now : 0
        if let paced { blendPacedStep(paced.element, from: paced.offset, by: paced.dy) }
        if traced, LoomHostClock.now - began > 0.004 {
            LoomGlideTrace.log("scroll.tick total=\(String(format: "%.2f", (LoomHostClock.now - began) * 1000)) flush=\(String(format: "%.2f", (flushed - began) * 1000)) glide=\(String(format: "%.2f", (glided - reaped) * 1000)) blend=\(String(format: "%.2f", (LoomHostClock.now - glided) * 1000))")
        }
        let busy = active || pending != nil || trackpadDirty, elapsed = LoomHostClock.now - lastInput
        if loomRustControls ? loom_wheel_idle(busy, tracking || gliding, elapsed, Self.gestureHold, Self.idleHold)
            : (!busy && elapsed > (tracking || gliding ? Self.gestureHold : Self.idleHold)) {
            (tracking, gliding) = (false, false)
            releaseGestureRate()
            stopFrames?(); stopFrames = nil
        } else if tracking, let e = trackpadElement, e.rendered {
            holdGestureRate(e)
        }
    }

    func holdGestureRate(_ e: Element) {
        guard LoomLayerScrollMotion.holdsGestureRate, let view, !view.rustScrollSurface, let layer = e.renderObject as? ScrollLayer else { return }
        let now = LoomHostClock.now, span = LoomLayerScrollMotion.rateHoldSpan
        if rateHold === layer, now < rateHoldEnd - span / 2, layer.holdsRate { return }
        if rateHold !== layer { releaseGestureRate() }
        guard layer.holdRate(for: span, screenRate: view.screenRate ?? 60) else { return releaseGestureRate() }
        (rateHold, rateHoldEnd) = (layer, now + span)
    }

    func releaseGestureRate() {
        guard let layer = rateHold else { return }
        (rateHold, rateHoldEnd) = (nil, 0)
        layer.releaseRate()
    }

    private func beginLive(_ s: State, _ e: Element) {
        endWheel()
        s.liveEnd?.cancel(); s.liveEnd = nil
        guard loomRustControls ? loom_wheel_activity(1, s.live, true, false, 0).notify : !s.live else { return }
        s.live = true
        view?.notifyLiveScroll(e, started: true)
    }

    func endLive(_ s: State, _ e: Element) {
        s.liveEnd?.cancel(); s.liveEnd = nil
        guard loomRustControls ? loom_wheel_activity(2, s.live, true, false, 0).notify : s.live else { return }
        s.live = false
        view?.notifyLiveScroll(e, started: false)
    }

    func scheduleLiveEnd(_ s: State, _ e: Element) {
        let plan = loomRustControls ? loom_wheel_activity(3, s.live, true, false, 0) : nil
        guard plan?.schedule ?? s.live else { return }
        s.liveEnd?.cancel()
        let work = DispatchWorkItem { [weak self, weak s, weak e] in
            guard let self, let s, let e else { return }
            self.endLive(s, e)
        }
        s.liveEnd = work
        scheduleLiveEndWork(plan?.delay ?? LoomLayerScrolling.liveEndDelay, work)
    }

    func yieldTouch() {
        (touchedScroll, trackpadGestureEnded) = (nil, true)
    }

    func reset(_ e: Element) {
        resetGlide(e)
        if pending?.element === e { pending = nil }
        if trackpadElement === e { (trackpad, trackpadDirty) = (nil, false) }
    }

    private func scroller(_ e: Element, in view: LoomView) -> (ScrollLayer?, LoomScrollTrack)? {
        if view.rustScrollSurface {
            guard loomRustControls ? loom_wheel_track(e.kind == .hscroll, e.style.scrollIndicators) : (e.kind != .hscroll && e.style.scrollIndicators) else { return nil }
            return LoomScrollTrack(width: e.frame.width, height: e.frame.height, contentHeight: e.contentSize.height, scrollerInsets: e.shownScrollerInsets,
                chromeInsets: (e.contentInsetTop, e.contentInsetBottom), style: LoomScrollIndicator.style, minimumTrack: LoomScroller.shortest).map { (nil, $0) }
        }
        guard let layer = e.renderObject as? ScrollLayer, !layer.horizontal, layer.showsIndicator else { return nil }
        return layer.scrollTrack(contentSize: e.contentSize).map { (layer, $0) }
    }

    private func scrollerTarget(at p: CGPoint) -> (Element, ScrollLayer?, LoomScrollTrack, CGRect)? {
        guard let view, let e = view.layerScrollTarget(at: p), let (l, track) = scroller(e, in: view) else { return nil }
        let r = view.rect(of: e)
        guard track.contains(CGPoint(x: p.x - r.minX, y: p.y - r.minY), at: e.scrollPosition) else { return nil }
        return (e, l, track, r)
    }

    func hover(at p: CGPoint?) {
        guard hold.element == nil, knobDrag == nil else { return }
        let target = p.flatMap { scrollerTarget(at: $0)?.1 }
        guard hovered !== target else { return }
        hovered?.setIndicatorExpanded(false); target?.setIndicatorExpanded(true)
        hovered = target
    }

    func scrollerMouseDown(at p: CGPoint) -> Bool {
        guard let view, let (e, l, track, r) = scrollerTarget(at: p) else { return false }
        if hovered !== l { hovered?.setIndicatorExpanded(false); hovered = l }
        l?.setIndicatorExpanded(true)
        if view.rustScrollSurface && loomRustControls {
            let step = loom_bar_down(track.indicator(e.scrollPosition), p.y, r.minY, view.renderer.scale, LoomView.input.modifiers.contains(.option), e.pageDistance)
            if step.holds { knobDrag = (e, CGFloat(step.grab)) }
            if step.scroll { view.scroll(e, toOffset: step.offset, animated: step.animate) }
            return true
        }
        let knob = track.rect(at: e.scrollOffset.y, expanded: l?.indicatorExpanded ?? true, scale: max(1, l?.contentsScale ?? view.renderer.scale)).offsetBy(dx: r.minX, dy: r.minY)
        hold.point = p
        switch LoomScrollerPress(at: p.y, knob: knob.minY, length: knob.height, jumps: LoomView.input.modifiers.contains(.option), page: e.pageDistance) {
        case let .holds(grab, moves):
            hold.take(e, grab: grab)
            return !moves || scrollerMouseDragged(at: p)
        case let .pages(distance):
            hold.take(e)
            view.scroll(e, toOffset: e.scrollOffset.y + distance, animated: true)
            pageOn(after: LoomScrollerHold.pause)
            view.installDragEscape()
            return true
        }
    }

    private func pageOn(after delay: Double = 0.1) {
        hold.pagesOn(after: delay) { [weak self] in if self?.followHold(pages: true) == true { self?.pageOn() } }
    }

    @discardableResult
    func followHold(pages: Bool = false) -> Bool {
        guard let view, let e = hold.element else { return false }
        let found = scroller(e, in: view), l = found?.0, holds = !view.isBusy(e) && (!pages || LoomView.primaryButtonDown())
        guard let offset = hold.offset(on: holds ? found?.1 : nil, at: hold.point.y - view.rect(of: e).minY,
                                       scale: max(1, l?.contentsScale ?? view.renderer.scale), pages: pages) else { return false }
        view.scroll(e, toOffset: offset, animated: false)
        l?.showIndicator()
        return true
    }

    func stopsPaging() -> Bool { hold.stopsPaging() }

    func scrollerMouseDragged(at p: CGPoint) -> Bool {
        guard let view, let drag = knobDrag else {
            hold.point = p
            followHold()
            return hold.element != nil
        }
        let e = drag.element
        guard let (l, track) = scroller(e, in: view) else { knobDrag = nil; return false }
        let top = view.rect(of: e).minY
        let offset = view.rustScrollSurface && loomRustControls ? CGFloat(loom_bar_drag(track.indicator(e.scrollPosition), p.y, top, view.renderer.scale, drag.grabFraction))
            : track.offset(at: p.y - top, grab: drag.grabFraction, from: e.scrollOffset.y, scale: max(1, l?.contentsScale ?? view.renderer.scale))
        view.scroll(e, toOffset: offset, animated: false)
        l?.showIndicator()
        return true
    }

    func scrollerMouseUp(at p: CGPoint) -> Bool {
        if let drag = knobDrag {
            knobDrag = nil
            if view?.rustScrollSurface != true { (drag.element.renderObject as? ScrollLayer)?.flashIndicator() }
        } else {
            view?.removeDragEscape()
            guard let e = hold.element else { return false }
            hold.take(nil)
            if view?.rustScrollSurface != true { (e.renderObject as? ScrollLayer)?.flashIndicator() }
        }
        hover(at: p)
        return true
    }

    func keyDown(_ event: LoomInputEvent) -> Bool {
        guard let view, let name = LoomKeyNames.navigation(event.keyCode), let e = view.layerScrollTarget(at: nil),
              let step = LoomFocusedControlKey.scrollStep(for: name, back: event.eventModifiers.contains(.shift), page: e.pageDistance) else { return false }
        let target = loomRustControls ? CGFloat(loom_scroll_shown(e.scrollPosition, step, e.maxScrollOffset)) : e.clampedScrollOffset(e.scrollOffset.y + step)
        view.scroll(e, toOffset: target, animated: !event.isARepeat)
        if !view.rustScrollSurface { (e.renderObject as? ScrollLayer)?.flashIndicator() }
        return true
    }
}

extension LoomView {
    var rustScrollSurface: Bool { rustDeferredLayout || rustPage?.isLive == true }
    var layerScrollMotion: LoomLayerScrollMotion {
        if let m = layerScroll { return m }
        let m = LoomLayerScrollMotion(view: self); layerScroll = m
        return m
    }

    func layerScrollTarget(at p: CGPoint?, bouncing: Bool = false) -> Element? {
        if loomRustControls, let page = rustPage, page.isLive { return page.wheelHit(p, horizontal: false, bouncing: bouncing) }
        if let p {
            if loomRustControls {
                if let e = hit(runtime.root, p, { loom_wheel_target($0.kind == .scroll, $0.frame.height, $0.contentSize.height, false, false) })?.0 { return e }
                return bouncing ? hit(runtime.root, p, { loom_wheel_target($0.kind == .scroll, 0, 0, true, $0.style.elastic != .none) })?.0 : nil
            }
            if let e = hit(runtime.root, p, { $0.kind == .scroll && $0.contentSize.height > $0.frame.height })?.0 { return e }
            guard bouncing else { return nil }
            return hit(runtime.root, p, { $0.kind == .scroll && $0.style.elastic != .none })?.0
        }
        return LoomFocusTraversal.firstScroll(in: runtime.root) { !$0.style.hidden } matches: { $0.kind == .scroll && $0.rendered && $0.maxScrollOffset > 0 }
    }

    public func isScrollTouched(_ e: Element) -> Bool { layerScroll?.touchedScroll === e }

    func didAutoscroll(_ e: Element) {
        if !rustScrollSurface { (e.renderObject as? ScrollLayer)?.flashIndicator() }
    }

    var handlesLiveScroll: Bool { runtime.hasHandler(Self.liveScrollHandler) }

    func notifyLiveScroll(_ e: Element, started: Bool, gesture: Bool = true) {
        notifyGestureObservers(e, started: started, gesture: gesture)
        reportLiveScroll(e, started: started)
    }
}
