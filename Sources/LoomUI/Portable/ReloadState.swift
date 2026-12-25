import Foundation
import LoomCore

@_spi(LoomDesktop) public struct LoomReloadState {
    public let slots: [String: Value]
    let row: LoomHeldRow?
    private let first: CGPoint?
    private let scrolls: [(id: String, offset: CGPoint)]
    private let strips: [(id: String, offset: CGFloat)]

    public init(_ runtime: LoomRuntime) {
        slots = Self.slots(of: runtime)
        let list = runtime.root.scroll { _ in true }
        row = list.flatMap { LoomHeldRow(firstShownIn: $0, of: runtime) }
        first = list?.scrollOffset
        var scrolls: [(id: String, offset: CGPoint)] = [], strips: [(id: String, offset: CGFloat)] = []
        runtime.root.forEachDescendant { e in
            guard e.kind.isScroll, e !== list, !e.isPager, !e.style.id.isEmpty, !e.isInactiveAlternative else { return }
            if e.kind == .scroll {
                if e.scrollOffset != .zero { scrolls.append((e.style.id, e.scrollOffset)) }
            } else {
                let offset = e.leadingScrollOffset(e.scrollOffset.x)
                if offset != 0 { strips.append((e.style.id, offset)) }
            }
        }
        (self.scrolls, self.strips) = (scrolls, strips)
    }

    static func slots(of runtime: LoomRuntime) -> [String: Value] {
        let secrets = runtime.secretSlotNames
        var slots: [String: Value] = [:]
        for slot in runtime.document.state where !secrets.contains(slot.name) {
            if let value = runtime.value(of: slot.name) { slots[slot.name] = value }
        }
        return slots
    }

    public func rowOffset(in runtime: LoomRuntime) -> (scroll: Element, offset: CGFloat)? {
        guard let scroll = runtime.root.scroll(where: { _ in true }), let target = row?.place(in: scroll, of: runtime)?.target else { return nil }
        return (scroll, target)
    }

    public func restoreScrolls(in runtime: LoomRuntime, _ place: (_ scroll: Element, _ offset: CGPoint) -> Void) {
        if row == nil, let first, let scroll = runtime.root.scroll(where: { _ in true }) { place(scroll, first) }
        for (id, offset) in scrolls {
            if let scroll = runtime.root.scroll(where: { $0.style.id == id }) { place(scroll, offset) }
        }
        for (id, offset) in strips {
            var strip: Element?
            runtime.root.forEachDescendant { if strip == nil, $0.style.id == id { strip = $0 } }
            if let strip, strip.kind == .hscroll { place(strip, CGPoint(x: strip.leadingScrollOffset(offset), y: strip.scrollOffset.y)) }
        }
    }
}

extension LoomReloadState {
    func hold(in view: LoomView, updateImmediately: Bool) {
        if let row { view.setScrollPosition(LoomView.LoomScrollPosition(key: row.key, offset: row.offset), updateImmediately: updateImmediately) }
    }

    func restore(in view: LoomView) {
        if row != nil { view.setScrollPosition(nil) }
        restoreScrolls(in: view.runtime) { scroll, offset in
            view.scroll(scroll, byX: offset.x - scroll.scrollOffset.x)
            if scroll.kind == .scroll { view.scroll(scroll, by: offset.y - scroll.scrollOffset.y) }
        }
    }
}

private extension Element {
    func scroll(where matches: (Element) -> Bool) -> Element? {
        if kind == .scroll, matches(self) { return self }
        for child in children where hostsChosenAlternative(child) {
            if let found = child.scroll(where: matches) { return found }
        }
        return nil
    }
}
