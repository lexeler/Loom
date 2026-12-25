#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

final class LoomViewScrolling {
    struct Move {
        weak var scroll: Element?
        var from: CGFloat
        var to: CGFloat
        let asked: CGFloat
        let endsAtBottom: Bool
        var shown: CGFloat
        var start: Double
        var duration: Double
        var progress: (Double) -> Double
        var completions: [(Bool) -> Void]

        var end: Double { start + duration }

        func finish(_ landed: Bool) {
            for completion in completions { completion(landed) }
        }
    }

    struct Watched {
        weak var element: Element?
        var offset: CGPoint
    }

    var moves: [Move] = []
    var watched: [Watched] = []
    var generation = -1
    var observers: [LoomScrollObserverRegistry.Entry] = []
    var nextObserver = 0
    var isNotifying = false
    var liveObservers: [(id: Int, observer: (Element, Bool) -> Void)] = []

    deinit {
        guard moves.contains(where: { !$0.completions.isEmpty }) else { return }
        let moves = moves
        DispatchQueue.main.async { for move in moves { move.finish(false) } }
    }

    func index(of element: Element) -> Int? {
        moves.firstIndex { $0.scroll === element }
    }

    func pause() -> [(move: Move, at: LoomPausedScroll)] {
        var paused: [(move: Move, at: LoomPausedScroll)] = []
        moves.removeAll { move in
            guard let scroll = move.scroll, scroll.scrollOffset.y == move.shown else { return false }
            paused.append((move, LoomPausedScroll(scroll, endsAtBottom: move.endsAtBottom, target: move.to, end: move.end)))
            return true
        }
        return paused
    }

    func resume(_ paused: [(move: Move, at: LoomPausedScroll)], now: Double) {
        for (var move, at) in paused {
            guard index(of: at.scroll) == nil else {
                move.finish(false)
                continue
            }
            let shift = at.scroll.scrollOffset.y - at.pausedAt
            move.shown += shift
            if abs(at.destination - move.to - shift) <= 0.01 {
                move.from += shift
            } else {
                move.from = move.shown
                if case let .fly(_, duration) = at.next(at: now) {
                    let curve = LoomTimingCurve(.named("easeOut"))
                    (move.start, move.duration, move.progress) = (now, duration, { curve.value(at: $0 / duration) })
                }
            }
            move.to = at.destination
            moves.append(move)
        }
    }
}

public extension LoomView {
    func firstScroll() -> Element? {
        updateIfPending()
        return scrollIndex.first(in: runtime)
    }

    func overscroll(of element: Element) -> CGFloat { element.overscrollY }
    func animatedScrollOffset(of element: Element) -> CGFloat? {
        scrolling.index(of: element) != nil || isGliding(element) ? element.scrollOffset.y : nil
    }

    var displayRate: Int? { nil }
    func isGliding(_ element: Element) -> Bool { surface.isGliding(element) }
    func isScrollTouched(_ element: Element) -> Bool { window != nil && surface.isScrollTouched(element) }

    func scroll(_ element: Element, toOffset y: CGFloat, animated: Bool, duration: Double = 0.35, timing: LoomTiming? = nil, completion: ((Bool) -> Void)? = nil) {
        updateIfPending()
        let target = LoomScrollNavigationPlan.clampedTarget(y, maxOffset: element.maxScrollOffset), animated = animated && duration > 0 && !LoomView.input.reducesMotion
        if LoomScrollNavigationPlan.shouldIgnoreUnanimatedOverscroll(animated: animated, overscrollY: element.overscrollY, currentOffset: element.scrollOffset.y, target: target, maxOffset: element.maxScrollOffset) {
            completion?(true)
            return
        }
        releaseHeldPositionForNavigation(element)
        surface.stopGlide(of: element)
        let from = element.scrollOffset.y, active = scrolling.index(of: element)
        if animated, let index = active, scrolling.moves[index].shown == from, scrolling.moves[index].to == target {
            if let completion { scrolling.moves[index].completions.append(completion) }
            return
        }
        let replaced = active.map { scrolling.moves.remove(at: $0) }
        guard animated, !LoomScrollNavigationPlan.isSettled(from, target: target) else {
            show(element, at: target)
            replaced?.finish(false)
            return completion?(true) ?? ()
        }
        let curve = timing.map(LoomTimingCurve.init), spring = LoomScrollNavigationPlan.spring(duration: duration)
        let viewport = element.frame.height
        let plan = LoomScrollNavigationPlan.plan(oldOffset: from, presentedOffset: from, target: target, viewportHeight: viewport, maxOffset: element.maxScrollOffset,
                                                 replacing: replaced != nil, contentPositionY: -from, duration: duration, now: LoomHostMotion.now())
        show(element, at: target)
        layOutScrolled()
        let far = plan.resolvedAfterSettle(presentedOffset: from, settledOffset: element.scrollOffset.y, viewportHeight: viewport)
        fly(element, from: plan.startPosition(far: far), to: -target, asked: target, endsAtBottom: plan.isBottomTarget, duration: duration,
            progress: { time in curve?.value(at: time / duration) ?? spring.progress(at: time) }, completions: completion.map { [$0] } ?? [])
        replaced?.finish(false)
    }

    internal func fly(_ element: Element, from start: CGFloat, to end: CGFloat, asked: CGFloat? = nil, endsAtBottom: Bool, duration: Double, progress: @escaping (Double) -> Double, completions: [(Bool) -> Void] = []) {
        let displacement = LoomScrollNavigationPlan.displacement(from: start, to: end, contentsScale: window?.backingScaleFactor ?? LoomRevealRuntimePlan.defaultRasterScale)
        let target = element.scrollOffset.y, now = LoomHostMotion.now()
        show(element, at: element.reachableOffset(target - displacement))
        scrolling.moves.append(LoomViewScrolling.Move(scroll: element, from: target - displacement, to: target, asked: asked ?? target, endsAtBottom: endsAtBottom, shown: element.scrollOffset.y,
                                                      start: now, duration: duration, progress: progress, completions: completions))
        LoomHostMotion.requestFrame(in: window)
        landLater(element, at: now + duration)
    }

    private func landLater(_ element: Element, at end: Double) {
        LoomHostMotion.later(LoomScrollNavigationPlan.flightRemaining(end: end, now: LoomHostMotion.now()) + LoomScrollNavigationPlan.trailPadding) { [weak self, weak element] in
            func flies() -> Bool { self?.scrolling.moves.contains { $0.scroll === element && abs($0.end - end) < 0.001 } == true }
            guard let self, let element, flies() else { return }
            advanceMoves()
            if flies() { landLater(element, at: end) }
        }
    }

    @discardableResult
    func scroll(id: String, toOffset y: CGFloat, animated: Bool, duration: Double = 0.35, timing: LoomTiming? = nil, completion: ((Bool) -> Void)? = nil) -> Bool {
        updateIfPending()
        guard let element = element(id: id), element.kind == .scroll else { return false }
        scroll(element, toOffset: y, animated: animated, duration: duration, timing: timing, completion: completion)
        return true
    }

    func scrollFlight(of element: Element) -> (from: CGFloat, remaining: Double)? {
        guard let index = scrolling.index(of: element) else { return nil }
        let move = scrolling.moves[index]
        guard move.shown == element.scrollOffset.y else { return nil }
        return (move.shown, LoomScrollNavigationPlan.flightRemaining(end: move.start + move.duration, now: LoomHostMotion.now()))
    }

    func visualScrollOffset(of element: Element) -> CGPoint { element.scrollOffset }
    func restingScrollOffset(of element: Element) -> CGFloat {
        guard let index = scrolling.index(of: element), scrolling.moves[index].shown == element.scrollOffset.y else { return element.scrollOffset.y }
        return scrolling.moves[index].to
    }

    func scroll(_ element: Element, by dy: CGFloat) { scrollByUser(element, by: dy) }

    func scrollByUser(_ element: Element, by dy: CGFloat) {
        cancelPendingMinimalReveal()
        surface.stopGlide(of: element)
        let stopped = scrolling.index(of: element).map { scrolling.moves.remove(at: $0) }
        releaseHeldPositionForNavigation(element)
        show(element, at: LoomScrollNavigationPlan.clampedTarget(element.scrollOffset.y + dy, maxOffset: element.maxScrollOffset))
        stopped?.finish(false)
    }

    @discardableResult
    func addScrollObserver(strips: Bool = false, _ observer: @escaping (Element) -> Void) -> Int {
        if scrolling.observers.isEmpty {
            (scrolling.watched, scrolling.generation) = ([], -1)
            if committed { watchScrolls() }
        }
        return LoomScrollObserverRegistry.add(nextId: &scrolling.nextObserver, observers: &scrolling.observers, strips: strips, observer: observer)
    }

    @discardableResult
    func addLiveScrollObserver(_ observer: @escaping (Element, Bool) -> Void) -> Int {
        scrolling.nextObserver += 1
        scrolling.liveObservers.append((scrolling.nextObserver, observer))
        return scrolling.nextObserver
    }

    func removeLiveScrollObserver(_ id: Int) { scrolling.liveObservers.removeAll { $0.id == id } }

    func userScrolled() { pendingReveal = nil }

    var observesLiveScroll: Bool { !scrolling.liveObservers.isEmpty }

    func liveScrolled(_ element: Element, started: Bool, gesture: Bool = true) {
        if started { releaseHeldPositionForNavigation(element) }
        guard gesture else { return }
        for (_, observer) in scrolling.liveObservers { observer(element, started) }
    }

    func removeScrollObserver(_ id: Int) { LoomScrollObserverRegistry.remove(id: id, from: &scrolling.observers) }

    func advanceScrolling() {
        advanceMoves()
        reportScrolling()
        if renderedTextState?.hasScrolled == true { dropRenderedText() }
        followScrolling()
    }

    var pagerBlocksSwipeBack: Bool { runtime.hasPagers && runtime.root.holdsTurnedPager(isRendered: isRendered) }

    func ownsHorizontalSwipe(atWindowPoint point: CGPoint, edgeZone: (CGFloat) -> CGFloat) -> Bool {
        let local = convert(point, from: nil)
        return holdsHorizontalSwipe(revealIsOpen: false, scrollsTitles: surface.scrollsTitles, edgeZone: edgeZone) { hosted.hit(local, where: $0).map { ($0.element, $0.local) } }
    }

    func takesUnconsumedWheel(_ event: LoomInputEvent) -> Bool {
        guard let onUnconsumedScrollWheel, shouldScroll?(event) != false, !holdsWheel(event) else { return false }
        return onUnconsumedScrollWheel(event)
    }

    @_spi(LoomDesktop) func holdsWheel(_ event: LoomInputEvent) -> Bool {
        let bounces = event.hasPreciseScrollingDeltas && !event.eventPhase.isEmpty && scrollElasticity != .none
        let isHorizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        return hosted.hit(convert(event.locationInWindow, from: nil)) { element in
            switch element.kind {
            case .scroll: element.contentSize.height > element.frame.height || (bounces && element.style.elastic != .none)
            case .hscroll: !element.isPager && element.contentSize.width > element.frame.width && (isHorizontal || !element.style.stripWheel)
            default: false
            }
        } != nil
    }

    internal func dropScrolling() {
        releaseHeldPositionForNavigation()
        scrollIndex.reset()
        let moves = scrolling.moves
        (scrolling.moves, scrolling.watched, scrolling.generation) = ([], [], -1)
        for move in moves { move.finish(false) }
    }

    private func show(_ element: Element, at y: CGFloat) {
        guard element.scrollOffset.y != y else { return }
        if !scrolling.observers.isEmpty { watchScrolls() }
        element.scrollOffset.y = y
        element.sticksToBottom = y >= element.maxScrollOffset - 0.5
        needsLayout = true
        LoomHostMotion.requestFrame(in: window)
    }

    private func advanceMoves() {
        guard !scrolling.moves.isEmpty else { return }
        let now = LoomHostMotion.now()
        if hasPendingUpdate, scrolling.moves.contains(where: { now >= $0.end }) { updateNow() }
        let moves = scrolling.moves
        scrolling.moves = []
        var ended: [(LoomViewScrolling.Move, Bool)] = []
        for var move in moves {
            guard let scroll = move.scroll, scroll.scrollOffset.y == move.shown else {
                ended.append((move, false))
                continue
            }
            let elapsed = max(0, now - move.start), done = now >= move.end
            show(scroll, at: min(max(0, done ? move.to : move.from + (move.to - move.from) * CGFloat(move.progress(elapsed))), scroll.maxScrollOffset))
            move.shown = scroll.scrollOffset.y
            if done {
                ended.append((move, LoomScrollNavigationPlan.isSettled(move.shown, target: move.asked)))
            } else {
                scrolling.moves.append(move)
            }
        }
        if !scrolling.moves.isEmpty { LoomHostMotion.requestFrame(in: window) }
        for (move, finished) in ended { move.finish(finished) }
    }

    internal func watchScrolls() {
        guard scrolling.generation != runtime.scrollTargetGeneration else { return }
        scrolling.generation = runtime.scrollTargetGeneration
        var next: [LoomViewScrolling.Watched] = []
        let known = scrolling.watched
        func watch(_ element: Element) {
            guard element.kind == .scroll || element.kind == .hscroll else { return }
            next.append(known.first { $0.element === element } ?? .init(element: element, offset: element.scrollOffset))
        }
        watch(runtime.root)
        runtime.root.forEachDescendant(watch)
        scrolling.watched = next
    }

    internal func reportScrolling() {
        guard !scrolling.observers.isEmpty else { return }
        watchScrolls()
        var next = 0
        while next < scrolling.watched.count {
            let index = next
            next += 1
            guard let element = scrolling.watched[index].element, element.scrollOffset != scrolling.watched[index].offset else { continue }
            scrolling.watched[index].offset = element.scrollOffset
            let outer = scrolling.isNotifying
            scrolling.isNotifying = true
            defer { scrolling.isNotifying = outer }
            for observer in scrolling.observers where element.kind == .scroll || observer.strips && !element.style.pager { observer.observer(element) }
        }
    }
}
#endif
