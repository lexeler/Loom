#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation

public typealias LoomPlatformLayer = SimpleLayer

extension SimpleLayer: Equatable {
    public static func == (a: SimpleLayer, b: SimpleLayer) -> Bool { a === b }
}

public typealias LoomPlatformCorners = CACornerMask

public extension LoomDocumentModal.Region {
    init(host: LoomHost, rect: CGRect, cornerRadius: CGFloat = 0, onHold: ((Bool) -> Void)? = nil, landing: (() -> LoomHostLayer?)? = nil) {
        self.init(view: host.hostView ?? LoomPlatformView(), rect: rect, cornerRadius: cornerRadius, onHold: onHold, landingLayer: landing.map { layer in { layer() as? LoomPlatformLayer } })
    }
}

public enum LoomModalMorph {
    public static let allCorners = LoomPlatformCorners.all
    public static var reduceMotion: () -> Bool = { LoomPortableInput.shared.reducesMotion }
    public static var beep: () -> Void = {}
}

extension LoomDocumentModal {
    static let platform = PlatformHost(reduceMotion: { LoomModalMorph.reduceMotion() }, morph: engineMorph, hold: { hideSource($0) }, arrowCursor: {}, prepare: { _, attach in attach(); return {} },
                                       controlImage: controlImage, displayedBounds: { $0.bounds }, controlShape: controlShape, overlayRoot: LoomModalView.isOverlayRoot,
                                       floatsAbove: { LoomModalView.floatsAboveModals($0) })

    static func engineMorph(_ request: MorphRequest) -> LoomDocumentModalMorphing? {
        if let bubble = LoomModalBubble(request) { return bubble }
        request.completion()
        return nil
    }

    private static func controlImage(_ view: LoomHostView, _ rect: CGRect?) -> LoomPixelImage? {
        let area = rect ?? view.bounds
        return view.window != nil && ModalMorphCapture.hasArea(area.size) ? view.picture(in: area) : nil
    }

    private static func controlShape(_ view: LoomHostView) -> (radius: CGFloat, corners: LoomPlatformCorners) {
        LoomModalMorphGeometry.controlShape(root: view, allCorners: .all, boundsSize: { $0.bounds.size }, overrideRadius: { _ in nil }, providedShape: {
            if let shape = $0 as? LoomMorphCornerProviding { return (shape.morphCornerRadius, shape.morphCorners) }
            return $0.cornerRadius > 0 ? ($0.cornerRadius, $0.maskedCorners) : nil
        }, layerCornerRadius: { ($0 as? LoomLayerView)?.hosted.cornerRadius ?? 0 }, children: { $0.subviews })
    }
}

extension LoomHostView: ModalHeldSource {
    var hostsVisualEffect: Bool { false }

    var heldOpacity: Float? {
        get { Float(alphaValue) }
        set { if let newValue { alphaValue = CGFloat(newValue) } }
    }

    func holdDidChange(_ isHeld: Bool) { (self as? LoomMorphHoldObserving)?.morphHoldDidChange(isHeld) }
}

extension LoomModalStage {
    func focus(_ target: LoomFocusTarget?) { window.makeFirstResponder(target) }

    func rect(fromScreen rect: CGRect, in view: LoomHostView) -> CGRect { view.convert(CGRect(origin: window.convertPoint(fromScreen: rect.origin), size: rect.size), from: nil) }
}

extension LoomHost {
    func addHost(_ child: LoomHost, below sibling: LoomHost? = nil) {
        guard let parent = hostView, let child = child.hostView else { return }
        parent.addSubview(child, positioned: sibling == nil ? .above : .below, relativeTo: sibling?.hostView)
    }

    func place(at origin: CGPoint) { frame.origin = origin }
}

extension LoomHostWindow {
    var isComposing: Bool { false }
}

public final class LoomDocumentModalView: LoomHostView {
    public final class HostedControl: LoomNativeControl {
        public let view: LoomHostView
        public var mountHost: LoomHost { view }
        public init(view: LoomHostView) { self.view = view }
        public func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    typealias Carrier = LoomDocumentModalCarrier

    public let loomView: LoomView
    public let containerHost = LoomPresentationHost(frame: .zero)
    public let contentView = LoomHostView(frame: .zero)
    private let contentControl: LoomViewSlot
    public var isOverlay = false
    public var redirectsMouse = false
    public var isMorphing = false
    public var onEvent: ((String, [Value]) -> Void)?
    public var onParentResize: ((CGSize) -> Void)?
    public var footerView: LoomHostView?
    var isPassivePreview = false
    var containerBinding = ModalContainerBinding()
    private let imageStore = LoomDocumentModalImageStore<LoomPixelImage>()
    private var context: LoomUIContext

    public var view: LoomHostView { self }
    var outline: CGFloat { get { cornerRadius } set { cornerRadius = newValue } }

    public var images: [String: LoomPixelImage] {
        get { imageStore.images }
        set { imageStore.images = newValue }
    }

    public init(frame: CGRect, chrome: LoomDocumentModal.Chrome) {
        contentControl = LoomViewSlot(contentView)
        imageStore.images = chrome.images
        footerView = chrome.footerView
        context = Self.context(chrome.context, imageStore)
        loomView = LoomView(document: chrome.document, context: context, initialState: chrome.state, frame: CGRect(origin: .zero, size: frame.size), trust: .app, rendersInitially: false)
        super.init(frame: frame)
        (autoresizingMask, contentView.isEventLess) = ([.width, .height], true)
        (loomView.backgroundToken, loomView.acceptsFocus) = ("clear", false)
        containerHost.followsElementFrame = true
        loomView.media = { [weak self] element, _ in self?.makeMedia(element) }
        loomView.onEmit = { [weak self] event, args in self?.onEvent?(event, args) }
        loomView.onUpdate = { [weak self] _ in self?.syncContainer() }
        addSubview(loomView)
        loomView.updateNow()
        containerHost.frame = containerFrame
    }

    required convenience init(frame: CGRect) {
        self.init(frame: frame, chrome: .init(document: ContainerLayout.document, state: [:], context: LoomUIContext(theme: .light, localize: { $0 })))
    }

    static func of(_ view: LoomHostView) -> LoomDocumentModalView? { view as? LoomDocumentModalView }

    private static func context(_ context: LoomUIContext, _ store: LoomDocumentModalImageStore<LoomPixelImage>) -> LoomUIContext {
        var context = context
        store.base = context.theme.images
        context.theme.images = { [weak store] in store?.image(named: $0) }
        return context
    }

    public override func hitTest(_ point: CGPoint) -> LoomHostView? {
        guard !isPassivePreview else { return nil }
        let hit = super.hitTest(point)
        return LoomDocumentModalViewPolicy.passesThrough(redirectsMouse: redirectsMouse, hitsChrome: hit === self || hit === loomView) ? nil : hit
    }

    public override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        for (name, value) in LoomDocumentModalViewPolicy.resizeStateValues(size: bounds.size) { loomView.runtime.set(name, value) }
        loomView.frame = bounds
        loomView.updateNow()
        onParentResize?(bounds.size)
    }

    func reattachContainer(_ view: LoomHost) {
        loomView.takeSubview(containerHost)
        containerHost.frame = containerFrame
    }

    func fly(_ content: LoomHostView, to rect: CGRect) {}
    func fly(_ layer: SimpleLayer, from rect: CGRect, of source: LoomHostView, to destination: CGRect) {}

    public func set(_ values: [String: Value], animation: (duration: Double, curve: LoomCurve?)? = nil) {
        guard LoomDocumentModal.apply(values, to: loomView.runtime) else { return }
        if let animation { loomView.runtime.animateNextFlush(animation.duration, curve: animation.curve) }
        loomView.updateNow()
    }

    public func value(_ key: String) -> Value? { loomView.runtime.value(of: key) }
    public func refreshContent() {
        loomView.updateNow()
        if let element = loomView.element(id: LoomDocumentModalViewPlan.contentElementID) { contentControl.applySlot(element) }
    }

    public func update(context: LoomUIContext) {
        self.context = Self.context(context, imageStore)
        loomView.update(context: self.context)
    }

    public func reload(_ document: Document) { loomView.reload(context: context, document: document) }
    public static func joinRunLoopCommit() {}

    func play(_ event: String, _ arguments: [Value], moving carriers: [Carrier] = [], content: LoomHostView? = nil, holdsLastFrame: Bool = false, completion: (() -> Void)? = nil) {
        _ = loomView.handle(event, arguments)
        LoomDocumentModalMotionPlan.run(carriers: carriers, movesValue: value("moves"), completion: completion) { carrier, id, end in
            switch carrier {
            case .chrome:
                return loomView.mirrorKeyframes(of: id, onto: self, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end)
            case .box:
                return loomView.mirrorKeyframes(of: id, onto: containerHost, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end)
            case .content:
                return content.map { loomView.mirrorKeyframes(of: id, onto: $0, holdsLastFrame: holdsLastFrame, completesWhenCut: true, completion: end) } ?? false
            case .flight:
                return false
            }
        }
        loomView.forgetKeyframeMirrors()
    }

    public func play(_ event: String, _ arguments: [Value], onto elements: [String: [String]]) { _ = loomView.handle(event, arguments) }

    private func makeMedia(_ element: Element) -> LoomNativeControl? {
        switch LoomDocumentModal.MediaSlot(element.style.image) {
        case .content: return contentControl
        case .footer: return footerView.map { HostedControl(view: $0) }
        case nil: return nil
        }
    }
}
#endif
