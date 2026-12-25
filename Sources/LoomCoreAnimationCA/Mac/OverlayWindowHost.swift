import AppKit
import LoomCore
import LoomGeometry

private final class LoomOverlayHostWindow: NSWindow {
    var takesKey = false
    override var canBecomeKey: Bool { takesKey }
}

extension NSWindow: OverlayWindowHost {
    package func orderOverlay(above window: NSWindow) {
        level = window.level
        order(.above, relativeTo: window.windowNumber)
    }

    package func takeOverlayKey() {
        (self as? LoomOverlayHostWindow)?.takesKey = true
        makeKey()
    }
}

package enum LoomScreens {
    package static var frames: [CGRect] { NSScreen.screens.map(\.frame) }
}

open class LoomOverlayPanel {
    public typealias Level = NSWindow.Level
    public static let standardLevel = Level.normal

    public let window: NSWindow
    private let presentation: OverlayPresentation<NSView, NSWindow>

    package init(content: NSView, screenFrame: CGRect, level: Level) {
        window = LoomOverlayHostWindow(contentRect: screenFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        presentation = OverlayPresentation(
            content: content, window: window,
            parent: \.superview, children: \.subviews, owner: \.window,
            placeholder: { hosted in
                let placeholder = NSView(frame: hosted.frame)
                placeholder.autoresizingMask = hosted.autoresizingMask
                return placeholder
            },
            attach: { view, host in host.addSubview(view, positioned: .above, relativeTo: nil) },
            restore: { view, home, sibling in
                home.addSubview(view, positioned: sibling == nil ? .below : .above, relativeTo: sibling)
            }
        )
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = level
        window.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        content.autoresizingMask = [.width, .height]
        window.contentView = content
    }

    open func update() {}

    open func stopFollowing(_ hosted: LoomKeyframeTarget) {}

    public func show(above target: NSWindow?, takesKey: Bool = false) {
        presentation.show(above: target, takesKey: takesKey)
        update()
    }

    public func rect(fromScreen rect: CGRect) -> CGRect {
        presentation.content.convert(window.convertFromScreen(rect), from: nil)
    }

    package func borrow(_ hosted: LoomHost, at frame: CGRect) {
        if let view = hosted.appKitView { borrow(view, at: frame) }
    }

    public func borrow(_ hosted: NSView, at frame: CGRect) {
        presentation.borrow(hosted, at: frame)
    }

    public func giveBack(_ hosted: NSView, to target: NSWindow) {
        target.disableScreenUpdatesUntilFlush()
        release(hosted)
        target.contentView = hosted
    }

    public func release(_ hosted: NSView) {
        stopFollowing(hosted)
        presentation.release(hosted)
    }

    public func giveBack(_ hosted: NSView) {
        stopFollowing(hosted)
        presentation.giveBack(hosted)
    }

    package func giveBackAll() {
        for hosted in presentation.lastFirst { giveBack(hosted) }
    }

    package func takeDown() {
        window.orderOut(nil)
        window.contentView = nil
    }
}

public enum LoomWindowPop {
    public static let scale = WindowPopScale.away
    package static let key = "loom.windowPop"
    package static var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private static let motion = WindowPopMotion<NSWindow>()

    public static func show(_ window: NSWindow, content: NSView?, fade: Double = LoomWindowPopTiming.fade, scaleDuration: Double = LoomWindowPopTiming.scale) {
        motion.show(window, content: content, fade: fade, scale: scaleDuration)
    }

    public static func hide(_ window: NSWindow, content: NSView?, duration: Double = LoomWindowPopTiming.hide, completion: (() -> Void)? = nil) {
        motion.hide(window, content: content, duration: duration, completion: completion)
    }

    public static func fadeInTitlebar(of window: NSWindow, duration: Double = 0.2) {
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        var views: [NSView] = buttons
        if window.titleVisibility == .visible, !window.title.isEmpty, let titlebar = buttons.first?.superview {
            views += titlebar.subviews.filter { $0 is NSTextField }
        }
        let alphas = views.map { ($0, $0.alphaValue) }
        alphas.forEach { $0.0.alphaValue = 0 }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            alphas.forEach { $0.0.animator().alphaValue = $0.1 }
        }, completionHandler: nil)
    }
}

extension NSWindow: WindowPopHost {
    package func startPop(_: NSView?) { alphaValue = 0 }
    package func whenOpen(_ play: @escaping () -> Void) { play() }

    package func scalePop(_ content: NSView, hiding: Bool, _ curve: LoomCurve) {
        guard let pop = WindowPopScale(hiding: hiding, reducesMotion: LoomWindowPop.reducesMotion(), size: content.frame.size, scale: content.window?.loomRasterScale) else { return }
        if content.layer == nil { content.wantsLayer = true }
        guard let layer = content.layer else { return }
        let animation = curve.animation(keyPath: "transform", from: NSValue(caTransform3D: CATransform3D(pop.from)), to: NSValue(caTransform3D: CATransform3D(pop.to)))
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = !pop.holds
        layer.add(animation, forKey: LoomWindowPop.key)
    }

    package func fadePop(to opacity: CGFloat, _: LoomTiming, duration: Double, completion: @escaping () -> Void) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            animator().alphaValue = opacity
        }, completionHandler: completion)
    }

    package func endPop(_ content: NSView?) {
        alphaValue = 1
        content?.layer?.removeAnimation(forKey: LoomWindowPop.key)
    }
}

public extension LoomHostWindow {
    func cover(with overlay: LoomHost) {
        guard let overlay = overlay.appKitView else { return }
        (self as? NSWindow)?.contentView?.addSubview(overlay)
    }
}

package extension LoomHost {
    var hostLayer: CALayer? { appKitView?.layer }
    var hostScale: CGFloat? { appKitView?.window?.loomRasterScale }
    var isPlaced: Bool { appKitView?.superview != nil }

    func place(at origin: CGPoint) {
        guard frame.origin != origin else { return }
        guard let view = appKitView else { return frame.origin = origin }
        view.setFrameOrigin(origin)
    }

    var hostIsFlipped: Bool { appKitView?.isFlipped ?? false }

    func displayedImage() -> CGImage? {
        guard let view = appKitView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }
}

extension NSView: LoomScaledRoot {}
extension NSWindow: LoomScaledWindow {
    package var scaledRoot: LoomScaledRoot? { contentView }
}

public extension LoomWindowScale {
    internal static let activation = NSWindow.didBecomeKeyNotification
    internal static let resizing = NSWindow.didResizeNotification
    internal static let screenChanges = [NSWindow.didChangeScreenNotification, NSWindow.didChangeBackingPropertiesNotification]

    func install(on window: NSWindow, percent: Int, display: @escaping (NSWindow) -> CGRect?) {
        windows.install(on: window, percent: percent) { ($0 as? NSWindow).flatMap(display) }
    }

    func metrics(for window: NSWindow) -> LoomInterfaceScale { windows.metrics(for: window) }

    func setMinimum(_ size: CGSize, for window: NSWindow) { windows.setMinimum(size, for: window) }
}

public extension LoomHostWindow {
    var displayColorSpace: CGColorSpace? {
        guard let window = self as? NSWindow else { return nil }
        return window.colorSpace?.cgColorSpace ?? (window.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace
    }
}

package extension NSWindow {
    var loomRasterScale: CGFloat { LoomWindowScale.shared.metrics(for: self).density }
}

package enum LoomLayerWindow {
    package static func of(_ layer: CALayer?) -> NSWindow? {
        var current = layer
        while let layer = current {
            if let view = layer.delegate as? NSView { return view.window }
            current = layer.superlayer
        }
        return nil
    }

    package static func displaySpace(of layer: CALayer?) -> CGColorSpace? {
        let window = of(layer)
        return window?.colorSpace?.cgColorSpace ?? (window?.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace
    }

    package static func isShown(_ layer: CALayer?) -> Bool {
        guard let window = of(layer) else { return false }
        return window.isVisible && window.occlusionState.contains(.visible)
    }
}
