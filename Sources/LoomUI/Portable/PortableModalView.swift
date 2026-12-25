#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation

public final class LoomModalView: LoomHostView, ModalHost {
    typealias Overlay = LoomViewWindow

    fileprivate final class Container: LoomHostView {
        var isResizing = false { didSet { if !isResizing { follow() } } }
        let clip = LoomHostView(frame: .zero)
        private let shade: LoomLayerView?
        private let shadow: LoomMenuShadowLayer?
        private let border: LoomLayerView?

        init(size: CGSize, style: Style, bordered: Bool, scale: CGFloat) {
            shadow = style.shadow ? LoomMenuShadowLayer(radius: LoomModalViewPlan.shadowBlurRadius, opacity: Float(LoomModalViewPlan.shadowAlpha)) : nil
            shade = shadow.map(LoomLayerView.init)
            border = bordered ? LoomLayerView(SimpleLayer()) : nil
            super.init(frame: CGRect(origin: .zero, size: size))
            (masksToBounds, cornerRadius, backgroundColor) = (false, style.cornerRadius, style.background ?? .clear)
            (clip.cornerRadius, clip.frame) = (style.cornerRadius, ModalContainerLayout.clip(in: size, bordered: bordered))
            border?.hosted.borderWidth = LoomModalViewPlan.borderWidth(scale: scale)
            border?.hosted.borderColor = style.border
            border?.hosted.cornerRadius = style.cornerRadius
            for part in [shade, border, clip].compactMap({ $0 }) { addSubview(part) }
            follow()
        }

        required convenience init(frame: CGRect) { self.init(size: frame.size, style: Style(), bordered: false, scale: 1) }

        override func frameSizeDidChange(from previous: CGSize) {
            super.frameSizeDidChange(from: previous)
            follow()
        }

        private func follow() {
            for part in [shade, border] { part?.frame = bounds }
            if isResizing {
                shadow?.frame = bounds.insetBy(dx: -LoomMenuShadowLayer.inset, dy: -LoomMenuShadowLayer.inset)
            } else {
                shadow?.update(roundedRect: bounds, cornerRadius: cornerRadius)
            }
        }
    }

    static var stack = ModalStack<LoomModalView>()
    public static var reduceMotion: () -> Bool = { LoomModalMorph.reduceMotion() }
    public static var installWindowEscapeHandler: ((LoomViewWindow, @escaping () -> Void) -> (() -> Void)?)?
    public static var isExternalOverlayRoot: ((LoomHostView) -> Bool)?
    public static var floatsAboveModals: (LoomHostView) -> Bool = { $0 is LoomFloatingAboveModals }

    public let content: LoomHostView
    public let style: Style
    public var onBackgroundClick: (() -> Void)?
    public var onPopoverKey: ((UInt16) -> Bool)?
    public var onEscape: (() -> Bool)?
    public var onAppear: (() -> Void)?
    public var onDisappear: (() -> Void)?
    public var onParentResize: ((CGSize) -> Void)?

    var overlayPresentation: LoomViewWindow?
    var state: ModalState<ModalViewSurface>
    private let container: Container
    private(set) lazy var surfaces = ModalSurfaces(view: ModalViewSurface.of(self), effect: nil, container: .of(container), clip: .of(container.clip), content: .of(content, settlesAtOnce: true))

    public var view: LoomHostView { self }
    public var containerView: LoomHostView { container }
    public var containerFrame: CGRect { surfaces.container.frame }

    private init(content: LoomHostView, size: CGSize, bounds: CGRect, scale: CGFloat, style: Style, traits: ModalTraits) {
        (self.content, self.style) = (content, style)
        state = ModalState(traits: traits, size: size)
        container = Container(size: traits.containerSize(for: state.contentSize, in: bounds.size), style: style, bordered: traits.bordered, scale: scale)
        super.init(frame: bounds)
        (masksToBounds, cornerRadius, autoresizingMask) = (false, style.inset, [.width, .height])
        backgroundColor = (style.fullScreen ? style.background : style.dim) ?? .clear
        content.frame = CGRect(origin: .zero, size: style.fullScreen ? container.clip.bounds.size : state.contentSize)
        if !traits.contentBelow { container.clip.addSubview(content) }
        addSubview(container)
        center()
    }

    required convenience init(frame: CGRect) {
        self.init(content: LoomHostView(frame: .zero), size: frame.size, bounds: frame, scale: 1, style: Style(), traits: ModalTraits())
    }

    deinit {
        removeEventHandlers()
        state.hold.release()
    }

    @discardableResult
    public static func present(_ content: LoomHostView, size: CGSize, in parent: LoomHostView, style: Style = Style(), appear: Appear = .bottomToCenter, animated: Bool = true, key: String? = nil,
                               options: Options = []) -> LoomModalView {
        let presentation = ModalPresentation<ModalViewSurface>(traits: style.traits(options), appear: appear, animated: animated, key: key)
        return present(presentation, in: .of(parent), overlay: nil) { traits in
            LoomModalView(content: content, size: size, bounds: parent.bounds.insetBy(dx: style.inset, dy: style.inset), scale: parent.window?.backingScaleFactor ?? 1, style: style, traits: traits)
        }
    }

    @discardableResult
    public static func present(_ content: LoomHostView, size: CGSize, for window: LoomViewWindow, style: Style = Style(), appear: Appear = .bottomToCenter, animated: Bool = true, key: String? = nil,
                               options: Options = []) -> LoomModalView? {
        guard let target = ModalWindowRoute<LoomViewWindow, LoomHostView, LoomViewWindow>(window, preserveFocus: options.contains(.preserveFocus), inset: style.inset,
            custom: { _ in nil }, redirect: { windowRedirect?($0) }, resolveOverlay: { _ in nil }, overlayWindow: { $0 },
            redirectParent: { parentViewRedirect?($0) }, content: \.contentView) else { return nil }
        if target.activate { target.window.makeKeyAndOrderFront(nil) }
        return present(content, size: size, in: target.parent, style: style, appear: appear, animated: animated, key: key, options: options)
    }

    public func isPresented(in window: LoomViewWindow) -> Bool { self.window === window }

    public func setFooter(_ view: LoomView?, height: CGFloat = 0) { replaceFooter(with: view.map { .of($0, settlesAtOnce: true) }, height: height) }

    public override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        parentDidResize(from: previous)
    }

    public override func hitTest(_ point: CGPoint) -> LoomHostView? {
        guard !traits.passive, let hit = super.hitTest(point) else { return nil }
        return accepts(.of(hit)) ? hit : nil
    }

    public override func deliver(_ event: LoomInputEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch event.eventKind {
        case .primaryDown: pressBegan(at: point)
        case .primaryUp: pressEnded(at: point)
        case .scroll where !traits.blocksScroll: super.deliver(event)
        default: break
        }
    }

    public override func mouseUp(with event: LoomInputEvent) { pressEnded(at: convert(event.locationInWindow, from: nil)) }
    public override func scrollWheel(with event: LoomInputEvent) { if !traits.blocksScroll { super.scrollWheel(with: event) } }
    public override var shownColor: LoomColor { layer?.shownBackground ?? backgroundColor }
}

extension LoomModalView {
    static var reduceMorph: () -> Bool { { true } }
    static var allCorners: LoomPlatformCorners { LoomModalMorph.allCorners }
    static var currentSource: (() -> ModalViewSurface?)? { nil }
    static func takeOwner() -> ModalViewSurface? { nil }
    static func takeSnapshot() -> (image: LoomPixelImage, screenRect: CGRect)? { nil }
    static func commit() {}

    var isComposingText: Bool { window?.isComposing == true }

    func anchorFrame(for size: CGSize) -> CGRect? { nil }
    func detachAnchor() {}
    func changeBorder(to size: CGSize, duration: Double?) {}
    func morph(_ flight: ModalMorphFlight<ModalViewSurface>, completion: @escaping () -> Void) -> LoomDocumentModalMorphing? { nil }

    func growContainer() {
        let growth = ModalGrowth(size: containerFrame.size, scale: window?.backingScaleFactor ?? 1), spring = ModalGrowth.spring
        let curve = LoomCurve(kind: .spring(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping, springDuration: ModalGrowth.duration), duration: ModalGrowth.duration, delay: 0)
        containerView.layer?.anchorPoint = .zero
        containerView.layer?.apply(curve, keyPath: "transform", from: growth.from, to: growth.to)
    }

    func paintDim(visible: Bool, handover: ModalDimHandover?, duration: Double) {
        guard let color = style.dim, let layer else { return }
        backgroundColor = visible ? color : .clear
        guard let handover else { return }
        run(layer, handover.alphas.compactMap { color.copy(alpha: $0) }, duration)
    }

    func clearDim(duration: Double) {
        guard let layer else { return }
        let from = shownColor
        backgroundColor = .clear
        run(layer, [from, from.copy(alpha: 0) ?? .clear], duration)
    }

    private func run(_ layer: SimpleLayer, _ colors: [LoomColor], _ duration: Double) {
        let curve = LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0), last = colors.count - 1
        let run = LoomLayerRun("backgroundColor", values: colors.map { .plain(.color($0)) }, begin: LoomHostMotion.now(), duration: duration) { part in
            let along = curve.progress(at: part * duration) * Double(last), index = max(0, min(last - 1, Int(along)))
            return (index, min(last, index + 1), along - Double(index))
        }
        LoomLayerRuns.of(layer).add(run, forKey: "modal.dim")
    }

    func observeClosing(of window: LoomViewWindow, _ action: @escaping () -> Void) -> () -> Void {
        let observer = NotificationCenter.default.addObserver(forName: LoomPresentedWindow.willCloseNotification, object: window, queue: nil) { _ in action() }
        return { NotificationCenter.default.removeObserver(observer) }
    }

    func bindEscape(in window: LoomViewWindow, _ action: @escaping () -> Void) -> (() -> Void)? { Self.installWindowEscapeHandler?(window, action) }

    func monitorInput(presses: Bool, _ consumes: @escaping (UInt16?) -> Bool) -> () -> Void {
        LoomView.input.monitor(presses ? [.keyDown, .primaryDown] : [.keyDown]) { [weak self] event in
            guard let window = self?.window, event.eventWindow === window else { return false }
            return consumes(event.eventKind == .primaryDown ? nil : event.keyCode)
        }.cancel
    }
}

final class ModalViewSurface: ModalSurface {
    private struct Known {
        weak var surface: ModalViewSurface?
    }

    private final class FrameMotion: LoomHostMotionPlayer {
        let target: CGRect
        var movesIn: LoomHostWindow? { view?.window }
        private weak var view: LoomHostView?
        private let start: CGRect
        private let begin = LoomHostMotion.now()
        private let duration: Double
        private let curve: LoomCurve
        private let show: (CGRect, Bool) -> Void

        init(_ view: LoomHostView, from start: CGRect, to target: CGRect, duration: Double, _ show: @escaping (CGRect, Bool) -> Void) {
            (self.view, self.start, self.target, self.duration, self.show) = (view, start, target, duration, show)
            curve = LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0)
        }

        func advance(to time: TimeInterval) -> Bool {
            let part = min(1, max(0, (LoomHostMotion.now() - begin) / duration)), along = CGFloat(curve.progress(at: part * duration))
            func mix(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * along }
            show(part < 1 ? CGRect(x: mix(start.minX, target.minX), y: mix(start.minY, target.minY), width: mix(start.width, target.width), height: mix(start.height, target.height)) : target, part >= 1)
            return part < 1
        }
    }

    private static var known: [ObjectIdentifier: Known] = [:]
    private(set) weak var view: LoomHostView?
    private let identity: ObjectIdentifier
    private var settlesAtOnce = false
    private var motion: FrameMotion?
    private var restingAlpha: CGFloat?

    private init(_ view: LoomHostView) { (self.view, identity) = (view, ObjectIdentifier(view)) }
    deinit { if Self.known[identity]?.surface == nil { Self.known[identity] = nil } }

    static func of(_ view: LoomHostView, settlesAtOnce: Bool = false) -> ModalViewSurface {
        let known = known[ObjectIdentifier(view)]?.surface
        let surface = known?.view === view ? known! : ModalViewSurface(view)
        Self.known[surface.identity] = Known(surface: surface)
        surface.settlesAtOnce = surface.settlesAtOnce || settlesAtOnce
        return surface
    }

    var window: LoomViewWindow? { view?.window }
    var parent: ModalViewSurface? { view?.superview.map { .of($0) } }
    var children: [ModalViewSurface] { view?.subviews.map { .of($0) } ?? [] }
    var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    var displayedBounds: CGRect { bounds }
    var floatsAboveModals: Bool { view.map(LoomModalView.floatsAboveModals) == true }
    var landsLive: Bool { false }
    var liveLanding: ModalLiveControl? { nil }
    var picture: LoomPixelImage? { nil }
    var outline: (radius: CGFloat, corners: LoomPlatformCorners) { view.map { LoomModalMorph.controlShape($0) } ?? (0, .all) }
    var hostsVisualEffect: Bool { false }

    var frame: CGRect {
        get { motion?.target ?? view?.frame ?? .zero }
        set {
            stopMoving()
            view?.frame = newValue
        }
    }

    var heldOpacity: Float? {
        get { (view?.alphaValue).map { Float($0) } }
        set { if let newValue, newValue != heldOpacity { view?.alphaValue = CGFloat(newValue) } }
    }

    func setFrameOrigin(_ origin: CGPoint) { frame = CGRect(origin: origin, size: frame.size) }
    func setFrameSize(_ size: CGSize) { frame = CGRect(origin: frame.origin, size: size) }

    func removeFromSuperview() {
        stopMoving()
        view?.removeFromSuperview()
        guard let restingAlpha else { return }
        view?.alphaValue = restingAlpha
        self.restingAlpha = nil
    }

    func insert(_ child: ModalViewSurface, below sibling: ModalViewSurface?) { insert(child, .below, sibling) }
    func insert(_ child: ModalViewSurface, above sibling: ModalViewSurface) { insert(child, .above, sibling) }

    private func insert(_ child: ModalViewSurface, _ order: LoomHostView.Order, _ sibling: ModalViewSurface?) {
        guard let child = child.view else { return }
        view?.addSubview(child, positioned: sibling == nil ? .above : order, relativeTo: sibling?.view)
    }

    func convert(screen rect: CGRect, in window: LoomViewWindow) -> CGRect { view?.convert(CGRect(origin: window.convertPoint(fromScreen: rect.origin), size: rect.size), from: nil) ?? rect }

    func play(_ animation: ModalLayerAnimation, holds: Bool, completion: (() -> Void)?) {
        guard let view else {
            completion?()
            return
        }
        let curve = ModalLayerAnimation.curve(duration: animation.duration, springs: animation.springs)
        let timing = LoomAnimationTiming(kind: curve.kind, duration: animation.duration, delay: 0)
        switch animation.change {
        case let .opacity(from, to):
            if !holds { view.alphaValue = to }
            view.showFade(from: Double(from), to: Double(to), timing) { [weak self] finished in
                if finished, holds { self?.rest(at: to) }
                completion?()
            }
        case let .position(from, to):
            if holds { view.setFrameOrigin(to) }
            view.slide(from: CGPoint(x: from.x - to.x, y: from.y - to.y), timing) { _ in completion?() }
        case let .scaleX(from, to): scale("x", from, to, curve, holds, completion)
        case let .scaleY(from, to): scale("y", from, to, curve, holds, completion)
        }
    }

    private func scale(_ axis: String, _ from: CGFloat, _ to: CGFloat, _ curve: LoomCurve, _ holds: Bool, _ completion: (() -> Void)?) {
        guard let layer = view?.layer else {
            completion?()
            return
        }
        layer.anchorPoint = .zero
        layer.apply(curve, keyPath: "transform.scale." + axis, from: from, to: to, removeOnCompletion: !holds) { _ in completion?() }
    }

    private func rest(at alpha: CGFloat) {
        guard let view else { return }
        restingAlpha = restingAlpha ?? view.alphaValue
        view.alphaValue = alpha
    }

    func change(to frame: CGRect, duration: Double?) {
        guard let view, let duration, duration > 0, !settlesAtOnce else {
            settle(at: frame, duration: duration)
            return
        }
        let start = view.frame
        stopMoving()
        let motion = FrameMotion(view, from: start, to: frame, duration: duration) { [weak self] shown, ended in
            self?.view?.frame = shown
            if ended { self?.stopMoving() }
        }
        self.motion = motion
        container?.isResizing = true
        LoomHostMotion.play(motion)
        LoomHostMotion.requestFrame()
    }

    private func settle(at frame: CGRect, duration: Double?) {
        guard let view else { return }
        let start = view.shownFrame.origin
        self.frame = frame
        guard let duration, duration > 0, start != frame.origin else { return view.stopSliding() }
        view.slide(from: CGPoint(x: start.x - frame.minX, y: start.y - frame.minY), LoomAnimationTiming(kind: .timing("easeOut"), duration: duration, delay: 0), completion: nil)
    }

    private func stopMoving() {
        guard let motion else { return }
        LoomHostMotion.stop(motion)
        self.motion = nil
        container?.isResizing = false
    }

    private var container: LoomModalView.Container? { view as? LoomModalView.Container }
}
#endif
