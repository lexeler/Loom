#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

extension LoomView: PagerStage {
    public func pagerWheel(_ event: LoomInputEvent) -> Bool {
        guard runtime.hasPagers else { return false }
        updateIfPending()
        let point = convert(event.locationInWindow, from: nil)
        return drivePager(event, inverted: LoomView.isScrollInverted,
                          hit: { hosted.hit(point, where: $0)?.element }, canTurn: { canTurn($0, towards: $1, at: point) }, settle: settle)
    }

    private func canTurn(_ pager: Element, towards delta: CGFloat, at point: CGPoint) -> Bool {
        guard !surface.holdsSwipedRow, hosted.hit(point, where: { $0 === pager }) != nil else { return false }
        return canTurnPager(pager, towards: delta, runtime: runtime, hit: { hosted.hit(point, where: $0)?.element }) { claimsEdge($0, at: point) }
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
            commitPagerSelection(pager, to: target, in: runtime, directInput: true)
            updateNow()
        }
        firePage(pager, position: CGFloat(pager.selectedPage), animated: true, flush: true)
        if pager.scrollOffset.x == from {
            pager.revealAnimationFrom = .nan
            releasePages(of: pager)
        }
        applyScroll(pager)
    }

    func endPaging() { endPaging { _ in } }
    func holdsLayout(in page: Element) -> Bool { layoutEngine.holdsLayout(in: page) }
    func layOutHeldChanges() { updateNow() }
    func applyScroll(_ pager: Element) { LoomHostMotion.requestFrame(in: window) }
    func firePage(_ pager: Element, position: CGFloat, animated: Bool, flush: Bool) { performPageAction(pager, position: position, animated: animated, flush: flush, in: runtime, update: updateNow) }
}
#endif
