import Foundation
import LoomCore

extension LoomView: PagerStage {
    func pager(at p: CGPoint) -> Element? {
        hit(runtime.root, p, { $0.isPager && $0.pageCount > 1 })?.0
    }

    public var pagerBlocksSwipeBack: Bool { runtime.hasPagers && runtime.root.holdsTurnedPager }

    public func ownsHorizontalSwipe(atWindowPoint windowPoint: CGPoint, edgeZone: (CGFloat) -> CGFloat) -> Bool {
        let p = convert(windowPoint, from: nil)
        let scrollsTitles: ((Element) -> Bool)? = renderer.segmentsCount > 0 ? { ($0.renderObject as? SegmentsLayer)?.maximumScrollOffset ?? 0 > 0 } : nil
        return holdsHorizontalSwipe(revealIsOpen: revealSession != nil, scrollsTitles: scrollsTitles, edgeZone: edgeZone) { hit(runtime.root, p, $0) }
    }

    public func pagerWheel(_ event: LoomInputEvent) -> Bool {
        pagerScrollWheel(event, at: convert(event.locationInWindow, from: nil))
    }

    func pagerScrollWheel(_ event: LoomInputEvent, at p: CGPoint) -> Bool {
        guard runtime.hasPagers else { return false }
        if event.eventPhase.contains(.began) || event.eventPhase.contains(.mayBegin) { pagerTarget = pager(at: p) }
        let target = pagerTarget
        let sign: CGFloat = target?.rightToLeft == true ? -1 : 1
        let (consumed, step) = paging.handle(event, inverted: LoomView.isScrollInverted) { delta in
            guard let e = target else { return false }
            return canBeginPaging(e, towards: delta * sign, at: p)
        }
        guard let e = target else { return consumed }
        switch step {
        case .none: break
        case let .begin(delta):
            paging.selectedAtStart = e.selectedPage
            catchPagerSettle(e)
            trackPager(e, delta * sign)
        case let .track(delta): trackPager(e, delta * sign)
        case .cancel:
            paging.selectedAtStart = nil
            settlePager(e, to: e.selectedPage)
        case let .release(velocity):
            let target = paging.releaseTarget(
                selected: e.selectedPage, count: e.pageCount, disabled: e.style.disabled,
                offset: e.pagerOffset, width: e.pageWidth, velocity: velocity * sign
            )
            settlePager(e, to: target)
        }
        return consumed
    }

    func topmostHit(at p: CGPoint, hasGuard: (Element) -> Bool) -> Bool {
        LoomWheelGuard.guards(hit(runtime.root, p, { _ in true })?.0, by: hasGuard)
    }

    private func canBeginPaging(_ e: Element, towards delta: CGFloat, at p: CGPoint) -> Bool {
        guard !e.style.disabled, e.rendered else { return false }
        let neighbor = delta > 0 ? e.selectedPage - 1 : e.selectedPage + 1
        guard neighbor >= 0, neighbor < e.pageCount, drawnContains(e, p) else { return false }
        if let row = revealSession?.element, case let .record(options) = row.style.reveal, options["edge"] != nil { return false }
        guard !runtime.hasBlocksPaging || !LoomWheelGuard.holdsPages(under: hit(runtime.root, p, { _ in true })?.0) else { return false }
        let blocker = hit(runtime.root, p) { x in
            (x.kind == .hscroll && !x.style.pager && x.contentSize.width > x.frame.width) || (x.style.reveal != .null && !x.style.disabled && revealEdgeBlocksPaging(x, at: p)) || x.style.onSwipe != nil
        }?.0
        return !LoomWheelGuard.guards(blocker) { $0 === e }
    }

    private func catchPagerSettle(_ e: Element) {
        guard let s = e.renderObject as? ScrollLayer, s.content.animation(forKey: LoomRevealMotion.key) != nil, let presented = s.content.presentation() else { return }
        let x = -presented.position.x
        s.cancelReveal()
        catchPager(e, at: x)
    }

    func holdsLayout(in page: Element) -> Bool { layoutEngine.holdsLayout(in: page) }

    func layOutHeldChanges() {
        revealsHeldLayouts = true
        updateNow()
        guard revealsHeldLayouts else { return }
        revealsHeldLayouts = false
        layoutEngine.layout(runtime.root, in: bounds.size)
    }

    private func settlePager(_ e: Element, to target: Int) {
        let width = e.pageWidth
        let selected = e.selectedPage
        let from = e.scrollOffset.x
        e.pagerOffset = 0
        e.revealAnimationFrom = from
        if target != selected {
            if e.style.binding != nil {
                runtime.writeBinding(e, .int(target))
            } else if let a = e.style.onChange {
                runtime.perform(action: a, on: e, arguments: [.int(target)])
            }
            firePage(e, position: CGFloat(target), animated: true, flush: false)
            updateNow()
            if e.selectedPage == target { return }
            firePage(e, position: CGFloat(e.selectedPage), animated: true)
        } else {
            firePage(e, position: CGFloat(selected), animated: true)
        }
        let rest = LayoutEngine.pagerRest(e, page: e.selectedPage, width: width)
        if rest == from {
            e.revealAnimationFrom = .nan
            pagerSettled(e)
            return
        }
        e.scrollOffset.x = rest
        applyScroll(e)
    }

    func pagerSettled(_ e: Element) {
        if paging.isPaging, pagerTarget === e { return }
        releasePages(of: e)
    }

    func endPaging() {
        paging.reset()
        guard let e = pagerTarget, e.isTurningPages else { return }
        pagerTarget = nil
        (e.renderObject as? ScrollLayer)?.cancelReveal()
        restPager(e)
    }

    func firePage(_ e: Element, position: CGFloat, animated: Bool, flush: Bool = true) {
        guard let a = e.style.onPage else { return }
        runtime.perform(action: a, on: e, arguments: [.double(Double(position)), .bool(animated)])
        if flush, runtime.hasPendingChanges { updateNow() }
    }
}
