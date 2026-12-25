import Foundation
import LoomCore

final class LoomViewPaging {
    var gesture = LoomPaging()
    weak var pager: Element?
}

protocol PagerStage: AnyObject {
    var paging: LoomViewPaging { get }
    func isRendered(_ element: Element) -> Bool
    func holdsLayout(in page: Element) -> Bool
    func layOutHeldChanges()
    func applyScroll(_ pager: Element)
    func firePage(_ pager: Element, position: CGFloat, animated: Bool, flush: Bool)
}

extension PagerStage {
    func isRendered(_ element: Element) -> Bool { element.rendered }

    func catchPager(_ e: Element, at x: CGFloat) {
        e.pagerOffset = e.pagerOffset(showing: x)
        e.scrollOffset.x = x
        applyScroll(e)
    }

    func trackPager(_ e: Element, _ delta: CGFloat) {
        let width = e.pageWidth
        guard width > 0 else { return }
        let selected = e.selectedPage
        let pages = e.layoutChildren
        let offset = LoomPaging.offset(e.pagerOffset, adding: delta, selected: selected, count: pages.count, width: width)
        if let neighbor = LoomPaging.neighbor(of: selected, offset: offset) {
            let page = pages[neighbor]
            if e.pagerKeep != neighbor {
                e.keepPage(neighbor)
                if page.resizeDeferred { page.invalidateLayout() }
                if page.awaitsLayout || holdsLayout(in: page) {
                    layOutHeldChanges()
                    if e.selectedPage == selected, e.pageCount == pages.count { e.pagerOffset = offset }
                    if !isRendered(page) { applyScroll(e) }
                    return
                }
            }
            if !isRendered(page) {
                e.pagerOffset = offset
                applyScroll(e)
                return
            }
        }
        e.pagerOffset = offset
        e.scrollOffset.x = LayoutEngine.pagerScroll(e, page: selected, offset: offset, width: width)
        applyScroll(e)
        firePage(e, position: CGFloat(selected) - e.pagerOffset / width, animated: false, flush: true)
    }

    func releasePages(of e: Element) {
        guard e.pagerKeep >= 0 else { return }
        e.keepPage(-1)
        applyScroll(e)
    }

    func restPager(_ e: Element) {
        e.revealAnimationFrom = .nan
        e.pagerOffset = 0
        e.scrollOffset.x = e.pagerRest
        e.keepPage(-1)
        applyScroll(e)
        firePage(e, position: CGFloat(e.selectedPage), animated: false, flush: true)
    }

    func drivePager(_ event: LoomInputEvent, inverted: Bool,
                    hit: ((Element) -> Bool) -> Element?, canTurn: (Element, CGFloat) -> Bool, onBegin: (Element) -> Void = { _ in },
                    settle: (Element, Int) -> Void) -> Bool {
        if event.eventPhase.contains(.began) || event.eventPhase.contains(.mayBegin) { paging.pager = hit { $0.isPager && $0.pageCount > 1 } }
        let pager = paging.pager, sign: CGFloat = pager?.rightToLeft == true ? -1 : 1
        let (consumed, step) = paging.gesture.handle(event, inverted: inverted) { delta in pager.map { canTurn($0, delta * sign) } ?? false }
        guard let pager else { return consumed }
        switch step {
        case .none: break
        case let .begin(delta):
            paging.gesture.selectedAtStart = pager.selectedPage
            onBegin(pager)
            trackPager(pager, delta * sign)
        case let .track(delta): trackPager(pager, delta * sign)
        case .cancel:
            paging.gesture.selectedAtStart = nil
            settle(pager, pager.selectedPage)
        case let .release(velocity):
            settle(pager, paging.gesture.releaseTarget(selected: pager.selectedPage, count: pager.pageCount, disabled: pager.style.disabled,
                                                offset: pager.pagerOffset, width: pager.pageWidth, velocity: velocity * sign))
        }
        return consumed
    }

    func canTurnPager(_ pager: Element, towards delta: CGFloat, runtime: LoomRuntime, hit: ((Element) -> Bool) -> Element?, edgeBlocked: (Element) -> Bool) -> Bool {
        let neighbor = pager.selectedPage + (delta > 0 ? -1 : 1)
        guard !pager.style.disabled, neighbor >= 0, neighbor < pager.pageCount else { return false }
        guard !runtime.hasBlocksPaging || !LoomWheelGuard.holdsPages(under: hit { _ in true }) else { return false }
        let blocker = withoutActuallyEscaping(edgeBlocked) { edgeBlocked in
            hit { element in
                element.kind == .hscroll && !element.style.pager && element.contentSize.width > element.frame.width || element.style.onSwipe != nil || edgeBlocked(element)
            }
        }
        return !LoomWheelGuard.guards(blocker) { $0 === pager }
    }

    func endPaging(cancelReveal: (Element) -> Void) {
        paging.gesture.reset()
        guard let pager = paging.pager else { return }
        paging.pager = nil
        guard pager.isTurningPages else { return }
        cancelReveal(pager)
        restPager(pager)
    }

    func commitPagerSelection(_ pager: Element, to target: Int, in runtime: LoomRuntime, directInput: Bool = false) {
        if pager.style.binding != nil {
            runtime.writeBinding(pager, .int(target))
        } else if let action = pager.style.onChange {
            runtime.perform(action: action, on: pager, arguments: [.int(target)], directInput: directInput)
        }
    }

    func performPageAction(_ pager: Element, position: CGFloat, animated: Bool, flush: Bool, in runtime: LoomRuntime, update: () -> Void) {
        guard let action = pager.style.onPage else { return }
        runtime.perform(action: action, on: pager, arguments: [.double(Double(position)), .bool(animated)])
        if flush, runtime.hasPendingChanges { update() }
    }
}

extension Element {
    var isTurningPages: Bool { pagerOffset != 0 || pagerKeep >= 0 }

    var holdsTurnedPager: Bool { holdsTurnedPager(isRendered: \.rendered) }

    func holdsTurnedPager(isRendered: (Element) -> Bool) -> Bool {
        guard !style.hidden else { return false }
        return isPager && !style.disabled && selectedPage > 0 && isRendered(self) || children.contains { $0.holdsTurnedPager(isRendered: isRendered) }
    }

    fileprivate func keepPage(_ page: Int) {
        pagerKeep = page
        touchPageContainers()
    }

    private func touchPageContainers() {
        for c in children where c.kind.isTransparent {
            c.touched = true
            c.touchPageContainers()
        }
    }
}

func holdsHorizontalSwipe(revealIsOpen: Bool, scrollsTitles: ((Element) -> Bool)?, edgeZone: (CGFloat) -> CGFloat, hit: ((Element) -> Bool) -> (Element, CGPoint)?) -> Bool {
    if revealIsOpen || hit({ $0.kind == .hscroll && !$0.style.pager && $0.contentSize.width > $0.frame.width }) != nil { return true }
    if let scrollsTitles, hit(scrollsTitles) != nil { return true }
    guard let (row, local) = hit({ $0.style.reveal != .null }) else { return false }
    let zone = edgeZone(row.frame.width)
    return local.x <= zone || local.x >= row.frame.width - zone
}
