import LoomCore
import LoomCoreAnimationCA

final class LoomRenderedTextState {
    struct Entry: FindEntry {
        weak var element: Element?
        weak var layer: CALayer?
        weak var box: TextBox?
        let sourceRange: NSRange
        let glyphs: LoomFindGlyphGroup
        let flatGeneration: Int?
        let revealed: Bool

        var text: NSString? { box?.string }
    }

    var registry = FindRegistry<Entry>()
    var overlays: [CAShapeLayer] = []
    var generation: UUID { registry.generation }
    var entries: [Entry] { registry.entries }
    let hasOldHighlights = false

    func clearHighlights() {
        for overlay in overlays { overlay.removeFromSuperlayer() }
        overlays.removeAll()
    }

    func invalidate() {
        registry.invalidate()
        clearHighlights()
    }
}

extension LoomView {
    func collectLiveText(state: LoomRenderedTextState, budget: inout Int) -> LoomRenderedTextSnapshot {
        Self.collectRenderedText(runtime.root, rootLayer: layer, state: state, budget: &budget, hidden: isHiddenOrHasHiddenAncestor, theme: theme)
    }

    static func collectRenderedText(_ root: Element, rootLayer: CALayer?, state: LoomRenderedTextState, budget: inout Int, hidden: Bool, theme: LoomTheme) -> LoomRenderedTextSnapshot {
        var segments: [LoomRenderedTextSegment] = []
        var omissions: Set<LoomRenderedTextSnapshot.Omission> = []
        func read(_ element: Element, flat: FlatLayer?, offset: CGPoint) {
            let box = element.textLayout as? TextBox
            guard box != nil || element.textLayout == nil else { return }
            let textLayer = element.renderObject as? TextLayer
            let layer: CALayer? = textLayer ?? flat
            let painted = flat?.displayedGeneration == flat?.generation && flat?.paintedContents != nil
            let facts = FindTextFacts(isLaidOut: box != nil, isSecret: box?.key.secret ?? !element.style.secretText.isEmpty, isEmpty: box?.string.length == 0,
                                      isDisplayed: textLayer.map { $0.displayedBox === box } == true || painted,
                                      isPlain: box?.key.host == nil && textLayer?.roll == nil && textLayer?.letters == nil && textLayer?.morph == nil && textLayer?.shader == nil)
            let (omitted, clip) = facts.omission { layer.flatMap { findClip(in: $0, root: rootLayer, viewport: false) } }
            if let omitted { omissions.insert(omitted) }
            guard let box, let clip else { return }
            let revealed = textLayer?.revealed == true
            let origin = TextLayer.origin(box, bounds: textLayer?.bounds ?? CGRect(origin: .zero, size: element.frame.size), inset: element.style.padding, align: element.style.textAlign)
            let shift = textLayer == nil ? CGPoint(x: origin.x + offset.x, y: origin.y + offset.y) : origin
            var group = LoomFindGlyphGroup()
            box.forEachFindGlyph(revealed: revealed, color: textLayer?.color ?? theme.color(element.effectiveForeground, default: "text"), budget: &budget) { glyph in
                if let glyph = glyph.moved(by: shift, visibleIn: clip) { group.append(glyph) }
            }
            segments += state.registry.add(group, of: box.string) { sourceRange, glyphs in
                LoomRenderedTextState.Entry(element: element, layer: layer, box: box, sourceRange: sourceRange, glyphs: glyphs,
                                            flatGeneration: textLayer == nil ? flat?.generation : nil, revealed: revealed)
            }
        }
        func visit(_ element: Element, flat: FlatLayer? = nil, offset: CGPoint = .zero) {
            guard budget >= 0, !element.style.hidden, element.style.opacity > 0 else { return }
            if element.isLazy, element.children.count < element.rowCount { omissions.insert(.unrealizedContent) }
            let ownFlat = element.renderObject as? FlatLayer
            let flat = ownFlat ?? flat
            let offset = ownFlat != nil ? CGPoint.zero : (element.kind.isTransparent ? offset : CGPoint(x: offset.x + element.frame.minX, y: offset.y + element.frame.minY))
            if element.kind == .text { read(element, flat: flat, offset: offset) }
            for child in element.children where element.hostsChosenAlternative(child) {
                visit(child, flat: flat, offset: flat == nil ? .zero : offset)
            }
        }
        if !hidden { visit(root) }
        if budget < 0 { omissions.insert(.limitExceeded) }
        return LoomRenderedTextSnapshot(generation: state.generation, segments: segments, omissions: omissions)
    }

    func laidText(of element: Element) -> NSString? { (element.textLayout as? TextBox)?.string }

    func buildRow(_ index: Int, of list: Element) -> Element? {
        guard let row = runtime.realize(list, row: index) else { return nil }
        updateNow()
        return row
    }

    func readProjectedRow(_ projected: (runtime: LoomRuntime, row: Element), like live: Element?, width: CGFloat, image: ((String) -> LoomPixelImage?)?, budget: inout Int,
                          read: (LoomRenderedTextSnapshot, LoomRenderedTextState) -> Void) -> Bool {
        let root = projected.runtime.root!
        var projectionTheme = theme
        projectionTheme.images = image
        projectionTheme.prefetchImages = nil
        projectionTheme.wallpaperProvider = nil
        projectionTheme.hostTextContentFilter = nil
        let textSystem = TextSystem(theme: projectionTheme)
        textSystem.sharedBoxes = nil
        textSystem.scale = self.renderer.scale
        guard let size = LoomLazyTextFindSupport.place(root, width: width, with: LayoutEngine(measurer: textSystem)) else { return false }
        let renderer = Renderer(theme: projectionTheme, offscreen: size)
        renderer.scale = self.renderer.scale
        renderer.textSystem = textSystem
        renderer.flattenRows = false
        renderer.flattenDrawnBoxes = false
        renderer.createMargin = 32_768
        renderer.keepMargin = 32_768
        renderer.render(root, removed: [], animation: 0)
        live.map { copyReveals(from: $0, to: projected.row) }
        let state = LoomRenderedTextState()
        read(Self.collectRenderedText(root, rootLayer: renderer.root, state: state, budget: &budget, hidden: false, theme: theme), state)
        renderer.detach(root)
        return true
    }

    private func copyReveals(from live: Element, to projected: Element) {
        if let source = live.renderObject as? TextLayer, let target = projected.renderObject as? TextLayer,
           source.revealed, source.keepsReveal(target.box) {
            target.revealForTextProjection()
        }
        guard live.children.count == projected.children.count else { return }
        for (source, target) in zip(live.children, projected.children) where source.node == target.node { copyReveals(from: source, to: target) }
    }

    public func rects(for match: LoomRenderedTextMatch) -> [CGRect] {
        precondition(Thread.isMainThread)
        guard let entry = findEntry(match), let layer = entry.layer, let root = self.layer,
              let clip = findClip(in: layer, viewport: true) else { return [] }
        let presented = layer.presentation() ?? layer
        let destination = root.presentation() ?? root
        return entry.rects(of: match, in: clip).compactMap { presented.convert($0, to: destination).cut(to: bounds) }
    }

    @discardableResult
    public func reveal(_ match: LoomRenderedTextMatch) -> Bool {
        precondition(Thread.isMainThread)
        guard let entry = findEntry(match), let layer = entry.layer else { return false }
        return reveal(entry.rects(of: match), of: entry.element, scale: renderer.scale) { scroll in
            ((scroll.renderObject as? ScrollLayer)?.content).map { content in { layer.convert($0, to: content) } }
        }
    }

    @discardableResult
    public func setFindHighlights(_ matches: [LoomRenderedTextMatch], selected: LoomRenderedTextMatch? = nil, color: CGColor, selectedColor: CGColor) -> Bool {
        precondition(Thread.isMainThread)
        guard let state = renderedTextState else { return matches.isEmpty && selected == nil }
        state.clearHighlights()
        guard state.registry.accepts(matches, selected: selected) else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        var highlights = FindHighlights<CALayer>()
        for run in FindHighlights<CALayer>.runs(matches) {
            guard let first = run.first, let entry = findEntry(first), let layer = entry.layer, let root = self.layer else { return false }
            guard let clip = findClip(in: layer, viewport: true) else { continue }
            let presented = layer.presentation() ?? layer
            let destination = root.presentation() ?? root
            for match in run {
                let rects = entry.rects(of: match, in: clip)
                guard rects.contains(where: { presented.convert($0, to: destination).cut(to: bounds) != nil }) else { continue }
                highlights.add(rects, to: layer, selected: match == selected)
            }
        }
        for (layer, normal, active) in highlights.marks {
            for (rects, fill) in [(normal, color), (active, selectedColor)] where !rects.isEmpty {
                let path = CGMutablePath()
                path.addRects(rects)
                let overlay = CAShapeLayer()
                overlay.actions = ["path": NSNull(), "fillColor": NSNull(), "position": NSNull(), "bounds": NSNull()]
                overlay.path = path
                overlay.fillColor = fill
                layer.addSublayer(overlay)
                state.overlays.append(overlay)
            }
        }
        return true
    }

    func invalidateRenderedText() {
        accessibilityGroupContext = nil
        dropRenderedText()
    }

    private func findEntry(_ match: LoomRenderedTextMatch) -> LoomRenderedTextState.Entry? {
        guard !hasPendingUpdate, !isHiddenOrHasHiddenAncestor, let entry = renderedTextState?.registry.entry(for: match),
              let element = entry.element, let layer = entry.layer, let box = entry.box, element.textLayout as? TextBox === box else { return nil }
        if let text = layer as? TextLayer {
            guard text.owner === element, text.displayedBox === box, text.revealed == entry.revealed else { return nil }
        } else if let flat = layer as? FlatLayer {
            guard flat.generation == entry.flatGeneration, flat.displayedGeneration == flat.generation else { return nil }
        } else { return nil }
        return findClip(in: layer, viewport: false) == nil ? nil : entry
    }

    private func findClip(in source: CALayer, viewport: Bool) -> CGRect? {
        Self.findClip(in: source, root: layer, viewport: viewport)
    }

    private static func findClip(in source: CALayer, root: CALayer?, viewport: Bool) -> CGRect? {
        guard let root else { return nil }
        let bounds = (source as? TextLayer).map { $0.bounds.insetBy(dx: -$0.rasterOutset.width, dy: -$0.rasterOutset.height) } ?? source.bounds
        let layers = sequence(first: source, next: \.superlayer).lazy.map { ancestor -> FindClipLayer in
            let isPlain = !ancestor.isHidden && ancestor.opacity > 0 && ancestor.mask == nil
                && (ancestor as? LoomLayer)?.shader == nil && (ancestor as? LoomLayer)?.hasFilters != true
                && CATransform3DIsAffine(ancestor.transform) && CATransform3DIsIdentity(ancestor.sublayerTransform)
            return FindClipLayer(isRoot: ancestor === root, isPlain: isPlain, clips: ancestor.masksToBounds, scrolls: ancestor is ScrollLayer, cornerRadius: ancestor.cornerRadius) {
                let from = viewport ? (ancestor.presentation() ?? ancestor) : ancestor
                let to = viewport ? (source.presentation() ?? source) : source
                return FindClipLayer.Placement(zero: from.convert(CGPoint.zero, to: to), x: from.convert(CGPoint(x: 1, y: 0), to: to),
                                               y: from.convert(CGPoint(x: 0, y: 1), to: to), bounds: from.convert(ancestor.bounds, to: to))
            }
        }
        return FindClip.rect(bounds, through: layers, viewport: viewport)
    }
}
