import Foundation
import LoomCore

extension LoomView: PagerStage {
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
        return drivePager(event, inverted: LoomView.isScrollInverted,
                          hit: { hit(runtime.root, p, $0)?.0 }, canTurn: { canBeginPaging($0, towards: $1, at: p) },
                          onBegin: catchPagerSettle, settle: settlePager)
    }

    func topmostHit(at p: CGPoint, hasGuard: (Element) -> Bool) -> Bool {
        LoomWheelGuard.guards(hit(runtime.root, p, { _ in true })?.0, by: hasGuard)
    }

    private func canBeginPaging(_ e: Element, towards delta: CGFloat, at p: CGPoint) -> Bool {
        guard e.rendered, drawnContains(e, p) else { return false }
        if let row = revealSession?.element, case let .record(options) = row.style.reveal, options["edge"] != nil { return false }
        return canTurnPager(e, towards: delta, runtime: runtime, hit: { hit(runtime.root, p, $0)?.0 }) {
            $0.style.reveal != .null && !$0.style.disabled && revealEdgeBlocksPaging($0, at: p)
        }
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
            commitPagerSelection(e, to: target, in: runtime)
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
        if paging.gesture.isPaging, paging.pager === e { return }
        releasePages(of: e)
    }

    func endPaging() {
        endPaging { ($0.renderObject as? ScrollLayer)?.cancelReveal() }
    }

    func firePage(_ e: Element, position: CGFloat, animated: Bool, flush: Bool = true) {
        performPageAction(e, position: position, animated: animated, flush: flush, in: runtime, update: updateNow)
    }
}
