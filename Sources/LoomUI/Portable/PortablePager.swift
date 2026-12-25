#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

final class LoomViewPaging {
    var gesture = LoomPaging()
    weak var pager: Element?
}

extension LoomView: PagerStage {
    public func pagerWheel(_ event: LoomInputEvent) -> Bool {
        guard runtime.hasPagers else { return false }
        updateIfPending()
        let point = convert(event.locationInWindow, from: nil)
        if event.eventPhase.contains(.began) || event.eventPhase.contains(.mayBegin) { paging.pager = hosted.hit(point) { $0.isPager && $0.pageCount > 1 }?.element }
        let pager = paging.pager, sign: CGFloat = pager?.rightToLeft == true ? -1 : 1
        let (consumed, step) = paging.gesture.handle(event, inverted: LoomView.isScrollInverted) { delta in pager.map { canTurn($0, towards: delta * sign, at: point) } ?? false }
        guard let pager else { return consumed }
        switch step {
        case .none: break
        case let .begin(delta):
            paging.gesture.selectedAtStart = pager.selectedPage
            trackPager(pager, delta * sign)
        case let .track(delta): trackPager(pager, delta * sign)
        case .cancel:
            paging.gesture.selectedAtStart = nil
            settle(pager, to: pager.selectedPage)
        case let .release(velocity):
            settle(pager, to: paging.gesture.releaseTarget(selected: pager.selectedPage, count: pager.pageCount, disabled: pager.style.disabled,
                                                           offset: pager.pagerOffset, width: pager.pageWidth, velocity: velocity * sign))
        }
        return consumed
    }

    private func canTurn(_ pager: Element, towards delta: CGFloat, at point: CGPoint) -> Bool {
        let neighbor = pager.selectedPage + (delta > 0 ? -1 : 1)
        guard !pager.style.disabled, !surface.holdsSwipedRow, neighbor >= 0, neighbor < pager.pageCount, hosted.hit(point, where: { $0 === pager }) != nil else { return false }
        guard !runtime.hasBlocksPaging || !LoomWheelGuard.holdsPages(under: hosted.hit(point) { _ in true }?.element) else { return false }
        let blocker = hosted.hit(point) { element in
            element.kind == .hscroll && !element.style.pager && element.contentSize.width > element.frame.width || element.style.onSwipe != nil || claimsEdge(element, at: point)
        }?.element
        return !LoomWheelGuard.guards(blocker) { $0 === pager }
    }

    private func claimsEdge(_ row: Element, at point: CGPoint) -> Bool {
        guard !row.style.disabled, case let .record(options) = row.style.reveal else { return false }
        return LoomSwipeOptionLists.edgeClaims(options) {
            let frame = rect(of: row)
            return (point.x - frame.minX, frame.width)
        }
    }

    private func settle(_ pager: Element, to target: Int) {
        let selected = pager.selectedPage, from = pager.scrollOffset.x
        pager.pagerOffset = 0
        pager.revealAnimationFrom = from
        pager.scrollOffset.x = pager.pagerRest
        if target != selected {
            if pager.style.binding != nil {
                runtime.writeBinding(pager, .int(target))
            } else if let change = pager.style.onChange {
                runtime.perform(action: change, on: pager, arguments: [.int(target)], directInput: true)
            }
            updateNow()
        }
        firePage(pager, position: CGFloat(pager.selectedPage), animated: true, flush: true)
        if pager.scrollOffset.x == from {
            pager.revealAnimationFrom = .nan
            releasePages(of: pager)
        }
        applyScroll(pager)
    }

    func endPaging() {
        paging.gesture.reset()
        guard let pager = paging.pager else { return }
        paging.pager = nil
        if pager.isTurningPages { restPager(pager) }
    }

    func holdsLayout(in page: Element) -> Bool { layoutEngine.holdsLayout(in: page) }
    func layOutHeldChanges() { updateNow() }
    func applyScroll(_ pager: Element) { LoomHostMotion.requestFrame(in: window) }

    func firePage(_ pager: Element, position: CGFloat, animated: Bool, flush: Bool) {
        guard let action = pager.style.onPage else { return }
        runtime.perform(action: action, on: pager, arguments: [.double(Double(position)), .bool(animated)])
        if flush, runtime.hasPendingChanges { updateNow() }
    }
}
#endif
