#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation

public protocol LoomWindowPresenter: AnyObject {
    func present(_ window: LoomPresentedWindow)
    func withdraw(_ window: LoomPresentedWindow)
    func place(_ window: LoomPresentedWindow, _ frame: CGRect)
    func setFullScreen(_ window: LoomPresentedWindow, _ full: Bool)
    func setTitle(_ window: LoomPresentedWindow, _ title: String)
}

open class LoomPresentedWindow: LoomViewWindow {
    public static let willCloseNotification = Notification.Name("LoomPresentedWindowWillClose")
    public static weak var presenter: LoomWindowPresenter?

    public var name = "Window"
    open override var title: String { didSet { Self.presenter?.setTitle(self, title) } }
    public var minSize = CGSize.zero
    public var ignoresMouseEvents = false
    public var closeInterceptor: (() -> Bool)?
    public var onToggleFullScreen: ((Bool) -> Void)?
    public var _canBecomeKey = true
    public private(set) var isShownFullScreen = false

    open func shownChanged(_ shown: Bool) {}
    open func fullScreenChanged(_ full: Bool) {}
    open func willClose() {}

    private func show(_ shown: Bool) {
        isVisible = shown
        shownChanged(shown)
        shown ? Self.presenter?.present(self) : Self.presenter?.withdraw(self)
    }

    open override func makeKeyAndOrderFront(_ sender: Any?) {
        show(true)
        if canBecomeKey { super.makeKeyAndOrderFront(sender) }
    }

    open override var isFullScreen: Bool? { super.isFullScreen ?? isShownFullScreen }
    open override var canBecomeKey: Bool { _canBecomeKey }
    open override func orderFrontRegardless() { show(true) }
    public func orderFront(_ sender: Any?) { show(true) }
    public func orderOut(_ sender: Any?) { show(false) }

    open func close() {
        guard closeInterceptor?() != true else { return }
        willClose()
        NotificationCenter.default.post(name: Self.willCloseNotification, object: self)
        show(false)
    }

    public func toggleFullScreen(_ sender: Any?) {
        isShownFullScreen.toggle()
        onToggleFullScreen?(isShownFullScreen)
        fullScreenChanged(isShownFullScreen)
        Self.presenter?.setFullScreen(self, isShownFullScreen)
    }

    public func setFrame(_ frame: CGRect, display: Bool, animate: Bool = false) {
        self.frame = frame
        Self.presenter?.place(self, frame)
    }

    open override func setFrameOrigin(_ origin: CGPoint) { setFrame(CGRect(origin: origin, size: frame.size), display: true) }
    public func slide(by offset: CGSize) { setFrame(frame.offsetBy(dx: offset.width, dy: offset.height), display: true) }

    public func fill(with content: LoomHostView) {
        root.subviews.forEach { $0.removeFromSuperview() }
        (content.frame, content.autoresizingMask) = (root.bounds, [.width, .height])
        root.addSubview(content)
    }
}

public final class LoomPopoverSurface {
    public enum Motion { case classic, reveal, bottomRight }

    private let view: LoomHostView
    private let shadow = LoomMenuShadowLayer(radius: 4, opacity: 0.3)
    private let shade: LoomLayerView
    private let opening = LoomHostView(frame: .zero)
    private var ground: LoomHostView
    private let tinted: Bool
    private let restore: () -> Void

    public init(_ host: LoomHost, in parent: LoomHost, frame: CGRect, corner: CGFloat, background: LoomColor) {
        let view = host.hostView ?? LoomHostView(frame: frame), old = (view.frame, view.autoresizingMask, view.cornerRadius, view.masksToBounds, view.backgroundColor)
        (self.view, ground, shade) = (view, view, LoomLayerView(shadow))
        tinted = view.backgroundColor.alpha == 0
        restore = { (view.frame, view.autoresizingMask, view.cornerRadius, view.masksToBounds, view.backgroundColor) = old }
        (view.autoresizingMask, view.masksToBounds) = ([], true)
        tint(background)
        move(to: frame, corner: corner)
        opening.isEventLess = true
        for part in [shade, opening, view] { parent.hostView?.addSubview(part) }
    }

    public func move(to frame: CGRect, corner: CGFloat) {
        (view.frame, view.cornerRadius, shade.frame) = (frame, corner, frame)
        shadow.update(roundedRect: shade.bounds, cornerRadius: corner)
    }

    public func tint(_ background: LoomColor) { if tinted { ground.backgroundColor = background } }

    public func appear(_ motion: Motion, from source: CGRect, of owner: LoomHost, completion: @escaping (Bool) -> Void) {
        guard let owner = owner.hostView, let parent = view.superview, let layer = view.layer else { return completion(true) }
        let frame = view.frame, start = owner.convert(source, to: parent), fade = LoomAnimationTiming.named("easeOut", 0.2)
        shade.fade(from: 0, to: 1, fade, completion: nil)
        guard motion != .reveal else { return reveal(layer, from: start, completion) }
        view.fade(from: 0, to: 1, fade, completion: completion)
        guard motion == .classic else { return }
        for part in [layer, shadow] {
            spring(0.4, on: part) { left in
                LoomLayerKeyframes.Pose(offset: CGPoint(x: (start.midX - frame.midX) * left, y: (start.midY - frame.midY) * left), scale: CGSize(width: 1 - 0.9 * left, height: 1 - 0.9 * left))
            }
        }
    }

    private func reveal(_ layer: SimpleLayer, from start: CGRect, _ completion: @escaping (Bool) -> Void) {
        let mask = SimpleLayer(), opening = opening
        var earlier: SimpleLayer?
        (mask.name, mask.backgroundColor) = (LoomKeyframeMirrorSampling.maskName, .black)
        spring(0.25, on: layer, { [weak view] left in
            guard let view else { return LoomLayerKeyframes.Pose() }
            func mix(_ from: CGFloat, _ to: CGFloat) -> CGFloat { to + (from - to) * left }
            let end = view.frame
            opening.frame = CGRect(x: mix(start.minX, end.minX), y: mix(start.minY, end.minY), width: mix(start.width, end.width), height: mix(start.height, end.height))
            mask.frame = opening.frame.offsetBy(dx: -end.minX, dy: -end.minY)
            (mask.cornerRadius, opening.cornerRadius) = (view.cornerRadius, view.cornerRadius)
            return LoomLayerKeyframes.Pose()
        }, completion: { [self] finished in
            layer.removeKeyframes()
            layer.mask = earlier
            ground(on: view)
            opening.frame = .zero
            completion(finished)
        })
        (earlier, layer.mask) = (layer.mask, mask)
        ground(on: opening)
    }

    private func ground(on next: LoomHostView) {
        guard next !== ground else { return }
        if next.backgroundColor.alpha == 0 { next.backgroundColor = ground.backgroundColor }
        ground.backgroundColor = .clear
        ground = next
    }

    private func spring(_ response: Double, on layer: SimpleLayer, _ look: @escaping (_ left: CGFloat) -> LoomLayerKeyframes.Pose, completion: ((Bool) -> Void)? = nil) {
        let spring = LoomSpringCurve(omega: 2 * .pi / response, damping: 1)
        layer.play(for: spring.settlingTime(distance: 1, tolerance: 0.001, rate: 10), holds: false, { look(CGFloat(spring.remaining(at: $0))) }, completion: completion)
    }

    public func fade(completion: @escaping () -> Void) {
        let curve = LoomAnimationTiming.named("easeOut", 0.15)
        [shade, opening].forEach { $0.fade(from: $0.shownOpacity, to: 0, curve, completion: nil) }
        view.fade(from: view.shownOpacity, to: 0, curve) { _ in completion() }
    }

    public func remove() {
        [view.layer, shadow].forEach { $0?.removeKeyframes() }
        for part in [shade, opening, view] { part.removeFromSuperview() }
        view.alphaValue = 1
        restore()
    }
}

public final class LoomFloatingPicture {
    private let view = LoomLayerView(SimpleLayer())

    public init(_ image: LoomPixelImage, frame: CGRect, in window: LoomViewWindow?) {
        view.hosted.contents = image
        view.frame = frame
        window?.root.addSubview(view)
    }

    public var shown: (frame: CGRect, alpha: CGFloat) { (view.shownFrame, CGFloat(view.shownOpacity)) }
    public func move(to frame: CGRect, alpha: CGFloat) { (view.frame, view.alphaValue) = (frame, alpha) }

    deinit { view.removeFromSuperview() }
}

open class LoomPictureLayer: LoomLayerProvider {
    public let layer = SimpleLayer()
    public var onResize: ((CGSize) -> Void)?
    public var nativeContent: LoomHostLayer { layer }
    public init(_ onResize: ((CGSize) -> Void)? = nil) { self.onResize = onResize }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        guard layer.bounds.size != size else { return }
        layer.bounds.size = size
        onResize?(size)
    }

    public func setImage(_ image: LoomPixelImage?, scale: CGFloat) { (layer.contents, layer.contentsScale) = (image, scale) }

    public func fadeOut(duration: Double, animated: Bool) {
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: duration, curve: .easeOut) : .immediate
        transition.updateAlpha(layer: layer, alpha: 0)
    }
}

public extension LoomHostView {
    func trackHover(moved: ((CGPoint?) -> Void)? = nil, exited: @escaping () -> Void = {}) -> LoomEventMonitor {
        var inside = false
        return LoomView.input.monitor([.entered, .moved, .exited]) { [weak self] event in
            guard let self else { return false }
            let here = window != nil && event.eventWindow === window
            if event.eventKind == .exited && !here { return false }
            if here && event.eventKind != .exited && !isHiddenOrHasHiddenAncestor {
                let point = convert(event.locationInWindow, from: nil)
                if bounds.contains(point) {
                    inside = true
                    moved?(point)
                    return false
                }
            }
            if inside {
                inside = false
                moved?(nil)
                exited()
            }
            return false
        }
    }
}
#endif
