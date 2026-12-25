import Foundation
import LoomCore

final class ScrollBar {
    struct Track {
        let element: Element
        let top: CGFloat
        let length: CGFloat
        let style: LoomScrollIndicator.Style?
        private let scroller: LoomScroller

        init?(_ e: Element) {
            guard ScrollBar.scrolls(e), e.style.scrollIndicators else { return nil }
            element = e
            style = ScrollBar.style(for: e)
            let shown = e.shownScrollerInsets, margin: CGFloat = e.kind == .tokenField ? 2 : 0
            let insets: (top: CGFloat, bottom: CGFloat)
            if let style {
                insets = LoomScrollIndicator.trackInsets(scroller: shown, chrome: (e.contentInsetTop, e.contentInsetBottom), style: style)
            } else {
                insets = (max(0, shown.top), max(0, shown.bottom))
            }
            top = insets.top
            length = e.frame.height - top - insets.bottom
            scroller = LoomScroller(start: top + margin, track: length - margin * 2, visible: e.frame.height, content: e.contentSize.height)
            guard length > margin * 2, scroller.isNeeded else { return nil }
        }

        var knob: CGRect { rect(expanded: false) }

        func rect(expanded: Bool) -> CGRect {
            let height = scroller.length(at: element.scrollOffset.y)
            let width: CGFloat = element.kind == .tokenField ? (expanded ? 8 : 6) : LoomScrollIndicator.width(expanded: expanded, style: style)
            return CGRect(x: element.frame.width - LoomScrollIndicator.inset(style: style) - width,
                          y: scroller.position(at: element.scrollOffset.y, length: height), width: width, height: height)
        }

        func contains(_ p: CGPoint) -> Bool {
            let edge = element.frame.width - LoomScroller.reach
            let left = style == nil ? edge : min(edge, knob.minX, rect(expanded: true).minX)
            return p.x >= left && p.y >= top && p.y < top + length
        }

        func offset(at y: CGFloat, grab: CGFloat) -> CGFloat {
            scroller.offset(dragging: y, grab: grab, length: scroller.length(at: element.scrollOffset.y))
        }
    }

    private(set) weak var shown: Element?
    private(set) weak var held: Element?
    private(set) var isPressed = false
    private var grab: CGFloat = 0
    var pointer = CGPoint.zero
    var isFrozen = false

    struct Hits {
        private(set) var scroll: (element: Element, local: CGPoint)?
        private(set) var cover: Element?

        mutating func found(_ e: Element, _ local: CGPoint) -> Bool {
            if scroll == nil, ScrollBar.scrolls(e), e.maxScrollOffset > 0 { scroll = (e, local) }
            if cover == nil, scroll != nil || ScrollBar.covers(e) { cover = e }
            return scroll != nil
        }
    }

    var canShow: Bool {
        #if os(Android)
        return false
        #else
        return !isFrozen
        #endif
    }

    func target(at p: CGPoint, in screen: Screen) -> (track: Track, at: CGPoint)? {
        canShow ? target(screen.barHits(at: p), in: screen) : nil
    }

    func target(_ hits: Hits, in screen: Screen) -> (track: Track, at: CGPoint)? {
        guard let (e, at) = hits.scroll, let front = hits.cover, let track = Track(e), track.contains(at), !screen.isBusy(e), !screen.isBusy(front) else { return nil }
        return sequence(first: front, next: \.parent).contains { $0 === e } ? (track, at) : nil
    }

    static func scrolls(_ e: Element) -> Bool { e.kind == .scroll || e.kind == .tokenField && !e.style.disabled }

    static func style(for e: Element) -> LoomScrollIndicator.Style? { e.kind == .scroll ? LoomScrollIndicator.style : nil }

    static func covers(_ e: Element) -> Bool {
        let s = e.style
        return Screen.interactive(e) || e.kind == .media || s.onDrag != nil || s.background != nil || s.backdrop != .null || s.swallowsScroll
    }

    func show(_ e: Element?) -> Element? {
        guard shown !== e else { return nil }
        defer { shown = e }
        return shown
    }

    func press(at p: CGPoint, jumps: Bool, in screen: Screen) -> (element: Element, offset: CGFloat)? {
        release()
        guard let (track, at) = target(at: p, in: screen) else { return nil }
        let e = track.element, knob = track.knob
        isPressed = true
        pointer = p
        switch LoomScrollerPress(at: at.y, knob: knob.minY, length: knob.height, jumps: jumps, page: e.pageDistance) {
        case let .holds(fraction, moves):
            (held, grab) = (e, fraction)
            return (e, moves ? track.offset(at: at.y, grab: fraction) : e.scrollOffset.y)
        case let .pages(distance):
            return (e, min(e.maxScrollOffset, max(0, e.scrollOffset.y + distance)))
        }
    }

    func offset(at y: CGFloat) -> CGFloat? {
        guard let held, let track = Track(held) else { return nil }
        let offset = track.offset(at: y, grab: grab)
        return abs(offset - held.scrollOffset.y) > 0.01 ? offset : nil
    }

    func letGo() { held = nil }

    func release() {
        held = nil
        isPressed = false
        isFrozen = false
    }
}
