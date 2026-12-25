#if LOOM_PORTABLE
import Foundation
import LoomCore

public struct LoomShownText {
    public struct Glyph {
        public let range: NSRange
        public let rect: CGRect
        public let line: Int

        public init(range: NSRange, rect: CGRect, line: Int) {
            (self.range, self.rect, self.line) = (range, rect, line)
        }
    }

    public let string: String
    public let glyphs: [Glyph]

    public init(string: String, glyphs: [Glyph]) {
        (self.string, self.glyphs) = (string, glyphs)
    }
}

public struct LoomTextHighlight {
    public let element: Element
    public let rects: [CGRect]
    public let color: LoomColor
}

final class LoomRenderedTextState {
    struct Entry: FindEntry {
        weak var element: Element?
        let text: NSString?
        let sourceRange: NSRange
        let glyphs: LoomFindGlyphGroup
    }

    var registry = FindRegistry<Entry>()
    var highlight: (([LoomTextHighlight]) -> Void)?
    var scrolls: [LoomViewScrolling.Watched] = []
    var hasScrolled: Bool { scrolls.contains { $0.element?.scrollOffset != $0.offset } }
    var generation: UUID { registry.generation }
    var entries: [Entry] { registry.entries }

    private(set) var hasOldHighlights = false

    func clearHighlights() {
        highlight?([])
        highlight = nil
        hasOldHighlights = false
    }

    func invalidate() {
        registry.invalidate()
        scrolls = []
        hasOldHighlights = highlight != nil
    }
}

private extension Element {
    var shownOrigin: CGPoint {
        sequence(first: self, next: \.parent).lazy.filter { !$0.kind.isTransparent }.reduce(layoutFrameInRoot.origin) {
            CGPoint(x: $0.x + $1.style.offsetX, y: $0.y + $1.style.offsetY)
        }
    }
}

extension LoomView {
    private struct ShownText {
        let root: Element
        let measurer: TextMeasurer
        let concealed: Set<String>
        let revealed: (Element) -> Bool

        func clip(of source: Element, viewport: Bool) -> CGRect? {
            let place = source.shownOrigin, reach = CGFloat(1 << 20)
            let layers = sequence(first: source, next: \.parent).lazy.map { element -> FindClipLayer in
                let style = element.style, isRoot = element === root, cuts = style.clip && !element.kind.isTransparent
                return FindClipLayer(isRoot: isRoot, isPlain: !style.hidden && style.opacity > 0 && !style.movesFindText && !concealed.contains(style.id),
                                     clips: cuts || element.kind.isScroll || isRoot, scrolls: element.kind.isScroll, cornerRadius: cuts ? style.cornerRadius : 0) {
                    FindClipLayer.Placement(bounds: CGRect(origin: element.shownOrigin, size: element.frame.size).offsetBy(dx: -place.x, dy: -place.y))
                }
            }
            return FindClip.rect(CGRect(origin: .zero, size: source.frame.size).insetBy(dx: -reach, dy: -reach), through: layers, viewport: viewport)
        }
    }

    var interactionHidden: Set<String> { concealed }

    private var shownText: ShownText { ShownText(root: runtime.root, measurer: layoutEngine.measurer, concealed: concealed, revealed: surface.revealsText) }

    func collectLiveText(state: LoomRenderedTextState, budget: inout Int) -> LoomRenderedTextSnapshot {
        guard !isHiddenOrHasHiddenAncestor else { return LoomRenderedTextSnapshot(generation: state.generation, segments: [], omissions: []) }
        return collect(shownText, state: state, budget: &budget)
    }

    private func collect(_ shown: ShownText, state: LoomRenderedTextState, budget: inout Int) -> LoomRenderedTextSnapshot {
        var segments: [LoomRenderedTextSegment] = []
        var omissions: Set<LoomRenderedTextSnapshot.Omission> = []
        func read(_ element: Element) {
            let style = element.style
            guard style.secretText.isEmpty else { return }
            let placed = surface.placedText(element, revealed: shown.revealed(element), by: shown.measurer)
            let isPlain = style.counter.isEmpty && style.roll == .null && LoomHostText.id(style.spans) == nil
            let facts = FindTextFacts(isLaidOut: placed != nil || !isPlain, isPlain: isPlain)
            let (omitted, clip) = facts.omission { shown.clip(of: element, viewport: false) }
            if let omitted { omissions.insert(omitted) }
            guard let placed, let clip else { return }
            let string = NSString(string: placed.string), source = LoomFindGlyphSource(string, without: []), room = budget
            budget = placed.glyphs.count <= room ? room - placed.glyphs.count : -1
            var group = LoomFindGlyphGroup()
            for glyph in placed.glyphs.prefix(room) {
                let ink = LoomFindGlyphSource.Ink(position: .zero, advance: glyph.rect.width, ascent: glyph.rect.height, descent: 0)
                let found = source.glyph(from: glyph.range.location, to: NSMaxRange(glyph.range), ink: ink, origin: CGPoint(x: glyph.rect.minX, y: glyph.rect.maxY), line: glyph.line)
                if let glyph = found?.moved(by: .zero, visibleIn: clip) { group.append(glyph) }
            }
            segments += state.registry.add(group, of: string) { LoomRenderedTextState.Entry(element: element, text: string, sourceRange: $0, glyphs: $1) }
        }
        func visit(_ element: Element) {
            guard budget >= 0, !element.style.hidden, element.style.opacity > 0 else { return }
            if element.isLazy, element.children.count < element.rowCount { omissions.insert(.unrealizedContent) }
            if element.kind.isScroll { state.scrolls.append(.init(element: element, offset: element.scrollOffset)) }
            if element.kind == .text { read(element) }
            for child in element.children where element.hostsChosenAlternative(child) { visit(child) }
        }
        visit(shown.root)
        if budget < 0 { omissions.insert(.limitExceeded) }
        return LoomRenderedTextSnapshot(generation: state.generation, segments: segments, omissions: omissions)
    }

    func laidText(of element: Element) -> NSString? { surface.placedText(element, revealed: false, by: layoutEngine.measurer).map { NSString(string: $0.string) } }

    func buildRow(_ index: Int, of list: Element) -> Element? {
        guard let row = runtime.realize(list, row: index) else { return nil }
        let session = surface.session, kept = session.keptElements
        session.keptElements = kept + [row]
        updateNow()
        session.keptElements = kept
        return row
    }

    func readProjectedRow(_ projected: (runtime: LoomRuntime, row: Element), like live: Element?, width: CGFloat, image: ((String) -> LoomPixelImage?)?, budget: inout Int,
                          read: (LoomRenderedTextSnapshot, LoomRenderedTextState) -> Void) -> Bool {
        let root = projected.runtime.root!
        var projectionTheme = theme
        projectionTheme.images = image
        guard let measurer = surface.textMeasurer(projectionTheme) else { return false }
        let layout = LayoutEngine(measurer: measurer)
        layout.scale = layoutEngine.scale
        guard LoomLazyTextFindSupport.place(root, width: width, with: layout) != nil else { return false }
        var revealed: Set<ObjectIdentifier> = []
        func reveal(like live: Element, _ projected: Element) {
            if live.kind == .text, surface.revealsText(of: live), live.textRuns == projected.textRuns { revealed.insert(ObjectIdentifier(projected)) }
            guard live.children.count == projected.children.count else { return }
            for (live, projected) in zip(live.children, projected.children) where live.node == projected.node { reveal(like: live, projected) }
        }
        live.map { reveal(like: $0, projected.row) }
        let state = LoomRenderedTextState()
        read(collect(ShownText(root: root, measurer: measurer, concealed: [], revealed: { revealed.contains(ObjectIdentifier($0)) }), state: state, budget: &budget), state)
        return true
    }

    public func rects(for match: LoomRenderedTextMatch) -> [CGRect] {
        precondition(Thread.isMainThread)
        guard let (entry, element) = findEntry(match), let clip = shownText.clip(of: element, viewport: true) else { return [] }
        let place = element.shownOrigin
        return entry.rects(of: match, in: clip).compactMap { $0.offsetBy(dx: place.x, dy: place.y).cut(to: bounds) }
    }

    @discardableResult
    public func reveal(_ match: LoomRenderedTextMatch) -> Bool {
        precondition(Thread.isMainThread)
        guard let (entry, element) = findEntry(match) else { return false }
        let isShown = reveal(entry.rects(of: match), of: element, scale: layoutEngine.scale) { scroll in
            { rect in
                let place = element.shownOrigin, content = scroll.shownOrigin
                return rect.offsetBy(dx: place.x - content.x + scroll.scrollOffset.x, dy: place.y - content.y + scroll.scrollOffset.y)
            }
        }
        updateIfPending()
        return isShown
    }

    @discardableResult
    public func setFindHighlights(_ matches: [LoomRenderedTextMatch], selected: LoomRenderedTextMatch? = nil, color: LoomColor, selectedColor: LoomColor) -> Bool {
        precondition(Thread.isMainThread)
        guard let state = renderedTextState else { return matches.isEmpty && selected == nil }
        state.clearHighlights()
        guard state.registry.accepts(matches, selected: selected) else { return false }
        var highlights = FindHighlights<Element>()
        for match in matches {
            guard let (entry, element) = findEntry(match) else { return false }
            highlights.add(entry.rects(of: match), to: element, selected: match == selected)
        }
        let shown = highlights.marks.flatMap { element, normal, active in
            [(normal, color), (active, selectedColor)].filter { !$0.0.isEmpty }.map { LoomTextHighlight(element: element, rects: $0, color: $1) }
        }
        guard !shown.isEmpty else { return true }
        state.highlight = { [weak surface] in surface?.highlight($0) }
        surface.highlight(shown)
        return true
    }

    private func findEntry(_ match: LoomRenderedTextMatch) -> (entry: LoomRenderedTextState.Entry, element: Element)? {
        guard !hasPendingUpdate, !isHiddenOrHasHiddenAncestor, let entry = renderedTextState?.registry.entry(for: match), let element = entry.element else { return nil }
        return (entry, element)
    }

    public func renderedRowsDidChange() { dropRenderedText() }

    public func spoilersDidChange() {
        textVisibilityGeneration &+= 1
        dropRenderedText()
    }
}
#endif
