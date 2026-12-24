import Foundation
import LoomCore
import LoomCoreAnimation
import LoomCoreAnimationCA
import LoomLayoutPlans
import LoomNavigation

public enum LoomEasing {
    public static var easeOutCirc: LoomStageTiming { LoomDrawerCurvePlan.easeOutCirc.timing.function }
    public static var easeInCirc: LoomStageTiming { LoomDrawerCurvePlan.easeInCirc.timing.function }
}

public struct LoomDrawerMotion: Equatable {
    let plan: LoomDrawerMotionPlan

    public var duration: TimeInterval { plan.duration }
    public var enter: LoomStageTiming { plan.enter.timing.function }

    public static func named(_ curve: String?, milliseconds: Double? = nil) -> LoomDrawerMotion {
        LoomDrawerMotion(plan: .named(curve, milliseconds: milliseconds))
    }
}

extension LoomView {
    static let liveDrawers = NSHashTable<LoomDrawer>.weakObjects()
}

private final class LoomDrawerSlot: LoomHostFramedControl {
    let view: LoomPlatformView

    init(_ view: LoomPlatformView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class LoomDrawerSource {
    weak var drawer: LoomDrawer?
    var presented: LoomDrawer?
}

public final class LoomDrawer: LoomDrawerHost {
    public let view: LoomView
    public private(set) var content: LoomView
    public let motion: LoomDrawerMotion
    public var maximumPanelWidth: CGFloat = 304 { didSet { view.needsLayout = true } }
    public var minimumGap: CGFloat = 36 { didSet { view.needsLayout = true } }
    public var scrimOpacity: CGFloat = 0.32
    public var rightToLeft: Bool = LoomView.interfaceRightToLeft
    public var onDismiss: (() -> Void)?
    public static var reducesMotion: () -> Bool = { LoomMotionPreferences.reduceMotion }
    public var isClosing: Bool { state.isClosing }
    var state = LoomDrawerState()
    private var keyMonitor: LoomEventMonitor?
    private let source = LoomDrawerSource()

    public init(content: LoomView, motion: LoomDrawerMotion = .named(nil)) {
        self.content = content
        self.motion = motion
        let source = self.source
        view = LoomView(document: LoomPlans.drawer, frame: .zero, media: { _, _ in source.drawer.map { LoomDrawerSlot($0.content) } }, trust: .app)
        source.drawer = self
        view.wantsLayer = true
        view.backgroundToken = "clear"
        view.autoresizingMask = [.width, .height]
        view.acceptsFocus = false
        view.onHostLayout = { [weak self] in self?.layout() }
        view.hostHitTest = { [weak self] _, fallback in self?.isClosing == true ? nil : fallback() }
        view.onHostPrimaryPointer = { [weak self] event, point in self?.pointer(event, at: point) ?? false }
        view.onWindowChange = { [weak self] change in
            guard case .attachment(nil) = change else { return }
            self?.watchKeys(false)
        }
        LoomView.liveDrawers.add(self)
        render()
    }

    deinit {
        keyMonitor?.cancel()
    }

    public static func hosting(_ view: LoomPlatformView) -> LoomDrawer? {
        LoomView.liveDrawers.allObjects.first { $0.view === view }
    }

    public var bounds: CGRect { view.bounds }

    var geometry: DrawerGeometry {
        DrawerGeometry(size: bounds.size, maximumPanelWidth: maximumPanelWidth, minimumGap: minimumGap, rightToLeft: rightToLeft)
    }

    public var panelWidth: CGFloat { geometry.panelWidth }
    public var panelFrame: CGRect { geometry.panelFrame }

    private func render() {
        view.runtime.set("view", .record(["panels": .list([.string(state.panel)])]))
        view.updateNow()
    }

    private func layout() {
        if content.frame != panelFrame { content.frame = panelFrame }
    }

    public func present(in parent: LoomPlatformView) {
        LoomView.liveDrawers.allObjects.filter { $0 !== self && $0.view.superview === parent }.forEach { $0.removeImmediately() }
        source.presented = self
        open {
            view.frame = parent.bounds
            parent.addSubview(view)
            content.frame = panelFrame
            content.layoutSubtreeIfNeeded()
        }
    }

    public func replaceContent(_ next: LoomView) {
        guard next !== content else { return }
        let transform = content.layer?.transform
        content = next
        next.frame = panelFrame
        state.replaceContent()
        render()
        if let transform { next.layer?.transform = transform }
    }

    public func dismiss() { close() }

    public func removeImmediately() { discard() }

    private func pointer(_ event: LoomPlatformEvent, at point: CGPoint) -> Bool {
        let pointer: LoomDrawerPointer
        switch event.eventKind {
        case .primaryDown: pointer = .down
        case .primaryDragged: pointer = .dragged
        case .primaryUp: pointer = .up
        default: return false
        }
        guard passesPointer(pointer, at: point) else { return true }
        if pointer == .dragged { view.nextResponder?.mouseDragged(with: event) } else { view.nextResponder?.mouseUp(with: event) }
        return true
    }

    func consumesKey(_ event: LoomInputEvent) -> Bool {
        !passesKey(event.keyCode, hasCommand: event.eventModifiers.contains(.command), sameWindow: view.window != nil && event.eventWindow === view.window)
    }

    func watchKeys(_ watches: Bool) {
        guard watches != (keyMonitor != nil) else { return }
        keyMonitor?.cancel()
        keyMonitor = watches ? LoomView.input.monitor([.keyDown]) { [weak self] in self?.consumesKey($0) ?? false } : nil
    }

    func leave() {
        view.removeFromSuperview()
        let callback = onDismiss
        onDismiss = nil
        source.presented = nil
        callback?()
    }

    var motionDuration: Double { LoomDrawer.reducesMotion() ? 0 : motion.duration }

    static let slideKey = "loom.drawer.slide"
    static let scrimKey = "loom.drawer.scrim"

    func play(_ transition: LoomDrawerTransition, completion: (() -> Void)?) {
        content.wantsLayer = true
        LoomLayerTransaction.begin(animated: false)
        if let completion { LoomLayerTransaction.onCompletion(completion) }
        func change(_ layer: LoomPluginLayer?, _ keyPath: String, key: String, _ track: LoomDrawerTransition.Track, curve: LoomDrawerCurvePlan, value: (CGFloat) -> Any) {
            guard let layer else { return }
            let presented = transition.entering ? nil : layer.presentation()?.value(forKeyPath: keyPath) ?? layer.value(forKeyPath: keyPath)
            let end = value(track.target)
            layer.setValue(end, forKeyPath: keyPath)
            guard transition.duration > 0 else { return }
            layer.add(LoomCurve.timed(curve.timing, duration: transition.duration, delay: 0).animation(keyPath: keyPath, from: presented ?? value(track.start), to: end), forKey: key)
        }
        let plan = motion.plan
        change(content.layer, "transform.translation.x", key: LoomDrawer.slideKey, transition.slide, curve: transition.entering ? plan.enter : plan.exit) { $0 }
        change(view.layer, "backgroundColor", key: LoomDrawer.scrimKey, transition.scrim, curve: transition.entering ? plan.scrimEnter : plan.scrimExit) { CGColor(gray: 0, alpha: $0) }
        LoomLayerTransaction.commit()
    }
}
