#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public final class LoomWindowRouter {
    private struct Handler<Action> {
        weak var owner: AnyObject?
        let priority: HandlerPriority
        let order: Int
        let modifiers: LoomModifierFlags?
        let action: Action

        static func runsBefore(_ a: Self, _ b: Self) -> Bool { a.priority == b.priority ? a.order > b.order : a.priority > b.priority }
    }

    private static let keypadEnter: UInt16 = 76
    private weak var window: LoomViewWindow?
    private var keys: [UInt16: [Handler<(LoomInputEvent) -> KeyHandlerResult>]] = [:]
    private var scrolls: [Handler<(LoomInputEvent) -> Bool>] = []
    private var responders: [Handler<() -> LoomFocusTarget?>] = []
    private var order = 0
    private weak var swipeOwner: LoomHostView?
    private var swipe: ((LoomInputEvent?) -> Void)?
    public var blocksSwipe: ((LoomViewWindow) -> Bool)?
    public private(set) var isSwipeBlocked = false
    public var isSwiping: Bool { swipe != nil && swipeOwner != nil }

    fileprivate init(_ window: LoomViewWindow) { self.window = window }

    private func handler<Action>(_ owner: AnyObject, _ priority: HandlerPriority, _ modifiers: LoomModifierFlags? = nil, _ action: Action) -> Handler<Action> {
        order += 1
        return Handler(owner: owner, priority: priority, order: order, modifiers: modifiers, action: action)
    }

    func setKey(_ code: UInt16, _ owner: AnyObject, _ priority: HandlerPriority, _ modifiers: LoomModifierFlags?, _ action: @escaping (LoomInputEvent) -> KeyHandlerResult) {
        keys[code, default: []].append(handler(owner, priority, modifiers, action))
    }

    func removeKey(_ code: UInt16, _ owner: AnyObject) { keys[code]?.removeAll { $0.owner == nil || $0.owner === owner } }

    func setScroll(_ owner: AnyObject, _ action: @escaping (LoomInputEvent) -> Bool) {
        scrolls.removeAll { $0.owner == nil || $0.owner === owner }
        scrolls.append(handler(owner, .gesture, nil, action))
    }

    func setResponder(_ owner: AnyObject, _ priority: HandlerPriority, _ responder: @escaping () -> LoomFocusTarget?) {
        responders.append(handler(owner, priority, nil, responder))
    }

    func removeResponder(_ owner: AnyObject) { responders.removeAll { $0.owner == nil || $0.owner === owner } }

    func removeAll(_ owner: AnyObject) {
        for code in keys.keys { removeKey(code, owner) }
        scrolls.removeAll { $0.owner == nil || $0.owner === owner }
        removeResponder(owner)
    }

    func track(_ owner: LoomHostView, _ update: @escaping (LoomInputEvent?) -> Void) {
        swipeOwner = owner
        swipe = update
    }

    public func abortSwipe() {
        let previous = swipe
        swipe = nil
        previous?(nil)
    }

    public func applyResponder() {
        for candidate in responders.sorted(by: Handler.runsBefore) where candidate.owner != nil {
            guard let responder = candidate.action() else { continue }
            window?.makeFirstResponder(responder)
            return
        }
    }

    public func send(_ event: LoomInputEvent) -> Bool {
        guard let window else { return false }
        switch event.eventKind {
        case .keyDown:
            return key(event, in: window) == .invoked
        case .scroll:
            window.mouseLocationOutsideOfEventStream = event.locationInWindow
            return scroll(event, in: window) || deliver(event, in: window)
        case .moved, .primaryDown, .primaryDragged, .primaryUp, .secondaryUp:
            window.mouseLocationOutsideOfEventStream = event.locationInWindow
            return deliver(event, in: window)
        case .secondaryDown:
            window.mouseLocationOutsideOfEventStream = event.locationInWindow
            abortSwipe()
            return deliver(event, in: window)
        default:
            return false
        }
    }

    private func deliver(_ event: LoomInputEvent, in window: LoomViewWindow) -> Bool {
        (window.root.hitTest(event.locationInWindow) as? LoomView)?.takesPointer(event) == true
    }

    private func key(_ event: LoomInputEvent, in window: LoomViewWindow) -> KeyHandlerResult {
        let code = event.keyCode == Self.keypadEnter ? NavigationKey.submit.rawValue : event.keyCode
        for handler in (keys[code] ?? []).sorted(by: Handler.runsBefore) where handler.owner != nil && window.isKeyWindow {
            if let modifiers = handler.modifiers, !event.eventModifiers.isSuperset(of: modifiers) { continue }
            let result = handler.action(event)
            if result != .rejected { return result }
        }
        return .invokeNext
    }

    private func scroll(_ event: LoomInputEvent, in window: LoomViewWindow) -> Bool {
        let began = event.eventPhase == .began
        if began, isSwiping { abortSwipe() }
        isSwipeBlocked = began && blocksSwipe?(window) == true
        for handler in scrolls.sorted(by: Handler.runsBefore) where handler.owner != nil {
            if handler.action(event) { return true }
        }
        guard isSwiping, !began else { return isSwiping }
        swipe?(event)
        if event.eventPhase == .ended || event.eventPhase == .cancelled { swipe = nil }
        return true
    }
}

public extension LoomViewWindow {
    private static var routers: [ObjectIdentifier: (window: Weak, router: LoomWindowRouter)] = [:]
    private struct Weak { weak var window: LoomViewWindow? }

    var router: LoomWindowRouter {
        if let known = Self.routers[ObjectIdentifier(self)], known.window.window === self { return known.router }
        Self.routers = Self.routers.filter { $0.value.window.window != nil }
        let router = LoomWindowRouter(self)
        Self.routers[ObjectIdentifier(self)] = (Weak(window: self), router)
        return router
    }
}

public extension LoomWindowBridge {
    static var portable: LoomWindowBridge {
        var bridge = LoomWindowBridge()
        bridge.inLiveSwiping = { $0.router.isSwiping }
        bridge.navigationSwipeBlocked = { $0.router.isSwipeBlocked }
        bridge.blocksNavigationSwipe = { $0.router.blocksSwipe?($0) == true }
        bridge.abortSwiping = { $0.router.abortSwipe() }
        bridge.ensureSwipeBlocker = { window, blocks in if window.router.blocksSwipe == nil { window.router.blocksSwipe = blocks } }
        bridge.setScrollWheelHandler = { $0.router.setScroll($1, $2) }
        bridge.trackSwipe = { $0.router.track($1, $2) }
        bridge.removeAllHandlers = { $0.router.removeAll($1) }
        bridge.removeObserver = { $0.router.removeResponder($1) }
        bridge.removeKeyHandler = { $0.router.removeKey($2, $1) }
        bridge.setKeyHandler = { $0.router.setKey($2, $1, $3, $4, $5) }
        bridge.setResponder = { $0.router.setResponder($1, $2, $3) }
        bridge.applyResponderIfNeeded = { $0.router.applyResponder() }
        return bridge
    }
}
#endif
