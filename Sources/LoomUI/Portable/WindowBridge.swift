import Foundation
import LoomCore
import LoomNavigation

public protocol LoomEventTransparentView: AnyObject {
    var isEventLess: Bool { get }
}

public struct LoomWindowBridge {
    public var inLiveSwiping: (LoomPlatformWindow) -> Bool = { _ in false }
    public var navigationSwipeBlocked: (LoomPlatformWindow) -> Bool = { _ in false }
    public var blocksNavigationSwipe: (LoomPlatformWindow) -> Bool = { _ in false }
    public var abortSwiping: (LoomPlatformWindow) -> Void = { _ in }
    public var ensureSwipeBlocker: (LoomPlatformWindow, @escaping (LoomPlatformWindow) -> Bool) -> Void = { _, _ in }
    public var setScrollWheelHandler: (LoomPlatformWindow, AnyObject, @escaping (LoomPlatformEvent) -> Bool) -> Void = { _, _, _ in }
    public var trackSwipe: (LoomPlatformWindow, LoomPlatformView, @escaping (LoomPlatformEvent?) -> Void) -> Void = { _, _, _ in }
    public var acceptsFirstMouse: (LoomPlatformWindow) -> Bool = { _ in true }
    public var removeAllHandlers: (LoomPlatformWindow, AnyObject) -> Void = { _, _ in }
    public var removeObserver: (LoomPlatformWindow, AnyObject) -> Void = { _, _ in }
    public var removeKeyHandler: (LoomPlatformWindow, AnyObject, UInt16) -> Void = { _, _, _ in }
    public var setKeyHandler: (LoomPlatformWindow, AnyObject, UInt16, HandlerPriority, LoomPlatformModifiers?, @escaping (LoomPlatformEvent) -> KeyHandlerResult) -> Void = { _, _, _, _, _, _ in }
    public var setResponder: (LoomPlatformWindow, AnyObject, HandlerPriority, @escaping () -> LoomPlatformResponder?) -> Void = { _, _, _, _ in }
    public var applyResponderIfNeeded: (LoomPlatformWindow) -> Void = { _ in }

    public init() {}
}

public extension LoomView {
    static var defaultBackgroundColor: () -> LoomColor {
        get { LoomAppearance.backgroundColor }
        set { LoomAppearance.backgroundColor = newValue }
    }
    static var defaultListBackgroundColor: () -> LoomColor {
        get { LoomAppearance.listBackgroundColor }
        set { LoomAppearance.listBackgroundColor = newValue }
    }
    #if LOOM_PORTABLE
    static var windowBridge = LoomWindowBridge.routed
    #else
    static var windowBridge = LoomWindowBridge()
    #endif
    static var isWindowLiveSwiping: (LoomPlatformWindow) -> Bool { { windowBridge.inLiveSwiping($0) } }
}

extension LoomPlatformWindow {
    var isCoveredBySheetOrMenu: Bool { hasOwnSheetOrMenu || LoomMenuPresenter.isShown }
}

public extension LoomPlatformView {
    func _mouseInside() -> Bool {
        guard let window else { return false }
        let point = window.mouseLocationOutsideOfEventStream
        guard let hit = window.contentView?.hitTest(point) else { return false }
        let transparent = (hit as? LoomEventTransparentView)?.isEventLess == true
        return (transparent || hit === self || hit.isDescendant(of: self)) && bounds.contains(convert(point, from: nil))
    }

    func onHorizontalSwipe(in window: LoomPlatformWindow?, _ handler: @escaping (inout LoomSwipeTracker, Bool) -> Bool) {
        guard let window else { return }
        let bridge = LoomView.windowBridge
        bridge.ensureSwipeBlocker(window) { $0.isCoveredBySheetOrMenu }
        bridge.setScrollWheelHandler(window, self) { [weak self, weak window] event in
            guard event.eventPhase == .began, let self, let window, !bridge.inLiveSwiping(window),
                  !(self is LoomNavigationStage && bridge.navigationSwipeBlocked(window)),
                  var tracker = LoomSwipeTracker(event, inverted: LoomSwipeInput.isInverted), self._mouseInside(),
                  handler(&tracker, true) else { return false }
            bridge.trackSwipe(window, self) { [weak self] event in
                guard let self else { return }
                if let event, event.eventKind == .scroll, event.eventPhase == .changed, !self._mouseInside() { return }
                let flings = (self as? LoomNavigationStage)?.swipeBackUsesDistanceThreshold == false
                guard var next = tracker.advanced(by: event, inverted: LoomSwipeInput.isInverted, width: self.bounds.width, flings: flings) else { return }
                _ = handler(&next, event != nil)
                tracker = next
            }
            return false
        }
    }
}
