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
    var userInterfaceLayoutDirection: LoomInterfaceDirection {
        get { explicitLayoutDirection ?? (LoomView.interfaceRightToLeft ? .rightToLeft : .leftToRight) }
        set {
            explicitLayoutDirection = newValue
            applyLayoutDirection()
        }
    }

    internal func applyLayoutDirection() {
        if turnLayout(rightToLeft: isRightToLeftLayout), committed { updateNow() }
    }

    var isRevealActive: Bool { surface.holdsSwipedRow }
    var isReordering: Bool { surface.isReordering }
    var allowsRevealDirection: ((CGFloat) -> Bool)? {
        get { surface.allowsSwipe }
        set { surface.allowsSwipe = newValue }
    }

    var isRevealOpen: Bool { surface.swipedRow?.isOpen == true }
    var isTrackingReveal: Bool { surface.swipedRow?.isTracked == true }

    func closeReveal(animated: Bool = true) { surface.closeSwipedRow() }

    func scroll(_ element: Element, byX dx: CGFloat) {
        guard element.moveStrip(by: dx) else { return }
        needsLayout = true
        LoomHostMotion.requestFrame(in: window)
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

    func hostedGlassFrame(id: String) -> CGRect? {
        guard let element = element(id: id), !element.style.backdrop.isNull else { return nil }
        if let frame = (surface as? LoomDesktopGlassPressSurface)?.pressedGlassFrame(of: element) { return frame }
        return rect(of: element)
    }

    func isGlassGrouped(id: String) -> Bool { element(id: id).map { sequence(first: $0, next: \.parent).contains { $0.style.glassGroup > 0 } } ?? false }
    func hostedGlassView(id: String) -> LoomHostView? { nil }
    func hostedGlassGroup(id: String) -> LoomHostedGlassGroup? { nil }
    func removeLayerAnimations(id: String) { element(id: id).map { surface.finishMotion(of: $0) } }
}

struct LoomBackingHides {
    private struct Entry {
        weak var surface: LoomViewSurface?
        weak var element: Element?
        var count: Int
    }

    private var entries: [Entry] = []

    mutating func change(_ element: Element, on surface: LoomViewSurface, hidden: Bool) -> Bool {
        entries.removeAll { $0.element == nil || $0.surface == nil }
        if let index = entries.firstIndex(where: { $0.element === element && $0.surface === surface }) {
            entries[index].count += hidden ? 1 : -1
            guard entries[index].count == 0 else { return false }
            entries.remove(at: index)
        } else {
            guard hidden else { return false }
            entries.append(Entry(surface: surface, element: element, count: 1))
        }
        return true
    }
}

struct LoomBackingTarget {
    private weak var surface: LoomViewSurface?

    init(_ element: Element, in view: LoomView, withHosted: Bool) { surface = view.surface }

    func isAttached(_ element: Element, in view: LoomView) -> Bool {
        surface === view.surface && !element.style.hidden && LoomLazyAnchor.isAttached(element, in: view.runtime)
    }

    var contentsScale: CGFloat { 1 }

    func frame(of element: Element, in view: LoomView) -> CGRect { element.frame }

    func picture(of element: Element, in view: LoomView, frame: CGRect, scale: CGFloat) -> LoomPixelImage? {
        guard surface === view.surface else { return nil }
        return view.surface.picture(of: element, scale: scale)
    }

    func displayed(in frame: CGRect, element: Element?, view: LoomView) -> (frame: CGRect, image: LoomPixelImage)? {
        guard let element, let surface, surface === view.surface, view.window != nil else { return nil }
        let shown = surface.shownFrame(of: element).frame
        let area = LoomElementPicturePlan.displayedArea(frame, model: view.rect(of: element), shown: shown, visible: view.visibleRect)
        guard !area.isEmpty, let image = view.snapshotPicture(in: area) else { return nil }
        return (area, image)
    }

    func conceal(_ hidden: Bool, element: Element?, in view: LoomView?, for seconds: TimeInterval?) {
        guard let element, let view, let surface, !hidden || surface === view.surface,
              view.backingHides.change(element, on: surface, hidden: hidden) else { return }
        surface.conceal(element, hidden)
        LoomHostMotion.requestFrame(in: view.window)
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
        return layer.picture ?? layer.sublayers?.lazy.compactMap { image(of: $0, native: native) }.first
    }
}
#endif
