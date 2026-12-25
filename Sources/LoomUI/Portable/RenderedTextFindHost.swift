import Foundation
import LoomCore

extension LoomView {
    public func renderedTextSnapshot(maximumGlyphs: Int = 262_144) -> LoomRenderedTextSnapshot {
        precondition(Thread.isMainThread)
        let state = renderedTextState ?? LoomRenderedTextState()
        renderedTextState = state
        state.invalidate()
        state.clearHighlights()
        var budget = min(max(0, maximumGlyphs), 1_048_576)
        guard !hasPendingUpdate else {
            return LoomRenderedTextSnapshot(generation: state.generation, segments: [], omissions: [.pendingUpdate])
        }
        return collectLiveText(state: state, budget: &budget)
    }

    public func isCurrent(_ snapshot: LoomRenderedTextSnapshot) -> Bool {
        precondition(Thread.isMainThread)
        return !hasPendingUpdate && renderedTextState?.generation == snapshot.generation
    }

    public func clearFindHighlights() {
        precondition(Thread.isMainThread)
        renderedTextState?.clearHighlights()
    }

    func dropRenderedText() {
        guard let state = renderedTextState else { return }
        state.invalidate()
        guard onRenderedTextInvalidated != nil else { return state.clearHighlights() }
        guard state.registry.startNotifying(true) else { return }
        DispatchQueue.main.async { [weak self, weak state] in
            guard let self, let state, self.renderedTextState === state else { return }
            state.registry.notified()
            self.onRenderedTextInvalidated?()
            if state.hasOldHighlights { state.clearHighlights() }
        }
    }

    func reveal(_ rects: [CGRect], of element: Element?, scale: CGFloat, into content: (Element) -> ((CGRect) -> CGRect)?) -> Bool {
        guard var reveal = FindReveal(rects) else { return false }
        let scrolls = element?.parent.map { sequence(first: $0, next: \.parent).filter(\.kind.isScroll) } ?? []
        for scroll in scrolls {
            guard let convert = content(scroll) else { return false }
            if scroll.kind == .scroll {
                let geometry = LoomRevealGeometry(viewport: scroll.frame.height, insetTop: scroll.contentInsetTop, insetBottom: scroll.contentInsetBottom, contentHeight: scroll.contentSize.height, scale: scale)
                if let y = reveal.offset(in: geometry, convert: convert) { self.scroll(scroll, toOffset: y, animated: false) }
            } else {
                self.scroll(scroll, byX: reveal.distance(from: scroll.scrollOffset.x, viewport: scroll.frame.width, content: scroll.contentSize.width, convert: convert))
            }
        }
        return true
    }
}
