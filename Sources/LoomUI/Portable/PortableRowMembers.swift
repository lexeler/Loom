#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry
import LoomNavigation

public protocol LoomFocusTargetProvider: AnyObject {
    var focusTarget: LoomFocusTarget? { get }
}

public protocol LoomFocusProvider: LoomNativeTextInput, LoomFocusTargetProvider {}

public struct LoomHostedGlassGroup {
    public let view: LoomHostView
}

public enum LoomInterfaceDirection {
    case leftToRight, rightToLeft
}

public extension LoomView {
    struct LoomScrollPosition: Equatable {
        public var key: Value
        public var offset: CGFloat
        public init(key: Value, offset: CGFloat) { (self.key, self.offset) = (key, offset) }
    }

    var userInterfaceLayoutDirection: LoomInterfaceDirection { runtime.root.rightToLeft ? .rightToLeft : .leftToRight }
    var isRevealActive: Bool { surface.holdsSwipedRow }
    var isReordering: Bool { surface.isReordering }
    var allowsRevealDirection: ((CGFloat) -> Bool)? {
        get { surface.allowsSwipe }
        set { surface.allowsSwipe = newValue }
    }

    func closeReveal(animated: Bool = true) { surface.closeSwipedRow() }

    func scroll(_ element: Element, byX dx: CGFloat) {
        guard element.moveStrip(by: dx) else { return }
        needsLayout = true
        LoomHostMotion.requestFrame()
    }

    func contentOffset(of id: String, in scroll: Element) -> CGFloat? {
        updateIfPending()
        if let row = LoomRevealRow.descendant(id, of: scroll), !row.style.hidden {
            return LoomRevealRuntimePlan.revealContentOffset(rowMinY: rect(of: row).minY, scrollMinY: rect(of: scroll).minY, scrollOffsetY: scroll.scrollOffset.y)
        }
        guard let row = runtime.realizeRow(withId: id, in: scroll) else { return nil }
        let chain = Array(sequence(first: row, next: \.parent))
        for rows in runtime.lazyForEaches {
            guard let (owner, top) = rows.verticalListPlace, owner === scroll, let index = rows.lazyRows?.firstIndex(where: { made in chain.contains { $0 === made } }), index < rows.rowOffsets.count else { continue }
            return top + rows.rowOffsets[index]
        }
        return nil
    }

    func scrollPosition() -> LoomScrollPosition? { firstScroll().flatMap { scrollPosition(of: $0) } }

    func scrollPosition(id: String) -> LoomScrollPosition? {
        element(id: id).flatMap { $0.kind == .scroll ? scrollPosition(of: $0) : nil }
    }

    func scrollPosition(of scroll: Element) -> LoomScrollPosition? {
        for rows in runtime.lazyForEaches {
            guard let (owner, top) = rows.verticalListPlace, owner === scroll,
                  let (key, offset) = LoomRowSearch.firstShown(in: rows, from: scroll.scrollOffset.y - top, height: scroll.frame.height, key: { runtime.rowKey(of: $0) }) else { continue }
            return LoomScrollPosition(key: key, offset: top + offset - scroll.scrollOffset.y)
        }
        return nil
    }

    func setScrollPosition(_ position: LoomScrollPosition?, updateImmediately: Bool = true) {
        guard let scroll = firstScroll() else { return }
        setScrollPosition(position, in: scroll, updateImmediately: updateImmediately)
    }

    func setScrollPosition(_ position: LoomScrollPosition?, in scroll: Element, updateImmediately: Bool = true) {
        scrolling.held.removeAll { $0.scroll == nil || $0.scroll === scroll }
        guard let position else { return }
        scrolling.held.append(.init(scroll: scroll, row: LoomHeldRow(key: position.key, offset: position.offset)))
        if updateImmediately, committed { updateNow() }
    }

    func anchorNextUpdate(_ position: LoomScrollPosition, in scroll: Element) {
        scrolling.held.removeAll { $0.scroll == nil || $0.scroll === scroll }
        scrolling.held.append(.init(scroll: scroll, row: LoomHeldRow(key: position.key, offset: position.offset), once: true))
    }

    @discardableResult
    func setScrollPosition(_ position: LoomScrollPosition?, inScrollWithID id: String, updateImmediately: Bool = true) -> Bool {
        guard let scroll = element(id: id), scroll.kind == .scroll else { return false }
        setScrollPosition(position, in: scroll, updateImmediately: updateImmediately)
        return true
    }

    internal func rebaseHeldRows() {
        for index in scrolling.held.indices {
            guard let scroll = scrolling.held[index].scroll, let offset = scrolling.held[index].row.settledOffset(in: scroll, of: runtime) else { continue }
            scrolling.held[index].row.offset = offset
        }
    }

    internal func placeHeldRows() -> Bool {
        var moved = false
        for index in scrolling.held.indices {
            guard let scroll = scrolling.held[index].scroll, let place = scrolling.held[index].row.place(in: scroll, of: runtime) else { continue }
            scrolling.held[index].row.index = place.index
            guard let target = place.target else { continue }
            scroll.scrollOffset.y = target
            scroll.sticksToBottom = target >= scroll.maxScrollOffset - 0.5
            moved = true
        }
        return moved
    }

    func hostedGlassFrame(id: String) -> CGRect? {
        element(id: id).flatMap { $0.style.backdrop.isNull ? nil : rect(of: $0) }
    }

    func isGlassGrouped(id: String) -> Bool { element(id: id).map { sequence(first: $0, next: \.parent).contains { $0.style.glassGroup > 0 } } ?? false }
    func hostedGlassView(id: String) -> LoomHostView? { nil }
    func hostedGlassGroup(id: String) -> LoomHostedGlassGroup? { nil }
    func removeLayerAnimations(id: String) { element(id: id).map { surface.finishMotion(of: $0) } }
}

public final class LoomElementBacking {
    private weak var view: LoomView?
    private weak var element: Element?
    private var isHidden = false

    public init(_ element: Element, in view: LoomView, withHosted: Bool = false) { (self.view, self.element) = (view, element) }
    deinit { show() }

    public var isAttached: Bool {
        guard let view, let element, !element.style.hidden else { return false }
        return sequence(first: element, next: \.parent).contains { $0 === view.runtime.root }
    }

    public func picture(scale: CGFloat? = nil) -> LoomPixelImage? {
        guard let view, let element else { return nil }
        let scale = scale ?? max(1, view.window?.backingScaleFactor ?? 1)
        return LoomElementPicturePlan.fits(element.frame.size, scale: scale) ? view.surface.picture(of: element, scale: scale) : nil
    }

    public func displayed(in frame: CGRect) -> (frame: CGRect, image: LoomPixelImage)? {
        guard let view, let element, view.window != nil else { return nil }
        let shown = view.surface.shownFrame(of: element).frame, area = frame.offsetBy(dx: shown.minX - view.rect(of: element).minX, dy: shown.minY - view.rect(of: element).minY).intersection(view.visibleRect)
        guard !area.isEmpty, let image = view.snapshotPicture(in: area) else { return nil }
        return (area, image)
    }

    public func hide(for seconds: TimeInterval? = nil) {
        conceal(true)
        if let seconds { DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in self?.show() } }
    }

    public func show() { conceal(false) }

    private func conceal(_ hidden: Bool) {
        guard isHidden != hidden, let view, let element else { return }
        isHidden = hidden
        view.surface.conceal(element, hidden)
        LoomHostMotion.requestFrame()
    }
}

public final class LoomTextGhost {
    let layer = SimpleLayer()
    private let ink: SimpleLayer?
    private let blurs: Bool
    public private(set) var image: LoomPixelImage?

    public init(_ image: LoomPixelImage? = nil, frame: CGRect = .zero, scale: CGFloat = 0, tint: LoomColor? = nil, blurs: Bool = false, name: String? = nil) {
        ink = tint.map { color in
            let ink = SimpleLayer(frame: CGRect(origin: .zero, size: frame.size))
            (ink.contents, ink.contentsTint) = (image, color)
            return ink
        }
        (self.image, self.blurs) = (image, blurs)
        layer.frame = frame
        layer.contents = image
        if scale > 0 { ([layer] + (ink.map { [$0] } ?? [])).forEach { $0.contentsScale = scale } }
        ink.map(layer.addSublayer)
    }

    deinit { layer.removeFromSuperlayer() }

    public var frame: CGRect { layer.frame }
    public var opacity: Double {
        get { Double(layer.opacity) }
        set { layer.opacity = Float(newValue) }
    }

    public var tintOpacity: Double {
        get { Double(ink?.opacity ?? 0) }
        set { ink?.opacity = Float(newValue) }
    }

    public var blurRadius: Double = 0 {
        didSet {
            guard blurs, blurRadius != oldValue, let image else { return }
            let scale = max(1, layer.contentsScale)
            layer.contents = blurRadius < 0.25 ? image
                : LoomImageTransform.apply(image, size: CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale), scale: scale, options: LoomImageOptions(radius: 0, blur: CGFloat(blurRadius))) ?? image
        }
    }

    public func attach(to host: LoomHost, below other: LoomTextGhost? = nil) {
        guard let parent = host.hostView?.layer else { return }
        if let other, let index = parent.sublayers?.firstIndex(where: { $0 === other.layer }) { parent.insertSublayer(layer, at: UInt32(index)) } else { parent.addSublayer(layer) }
    }

    public func pose(y: Double, scale: Double) { layer.setAffineTransform(LoomTransform(a: CGFloat(scale), b: 0, c: 0, d: CGFloat(scale), tx: 0, ty: CGFloat(y))) }

    public func mark(_ image: LoomPixelImage) {
        layer.contentsGravity = .center
        layer.contents = image
        self.image = image
    }

    public func center(in rect: CGRect, atLeast size: CGSize? = nil) {
        let size = size.map { CGSize(width: max(rect.width, $0.width), height: max(rect.height, $0.height)) } ?? layer.bounds.size
        layer.frame = CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
    }

    public func motion(_ carrier: String, in host: LoomHost) -> LoomKeyframePlayer.Target { .play(carrier, on: layer) }
}

public enum LoomLayerSnapshot {
    public static func image(of layer: LoomHostLayer, native: (scale: CGFloat, space: LoomColorSpace)? = nil) -> LoomPixelImage? {
        guard let layer = layer as? SimpleLayer else { return nil }
        return layer.contents as? LoomPixelImage ?? layer.sublayers?.lazy.compactMap { image(of: $0, native: native) }.first
    }
}
#endif
