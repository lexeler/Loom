import Foundation
import LoomCore

protocol PagerStage: AnyObject {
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
