import Foundation
import LoomCore
import LoomNavigation

public protocol LoomRoutedWindow: LoomHostWindow {
    var router: LoomWindowRouter { get }
    var blocksSwipe: ((LoomPlatformWindow) -> Bool)? { get set }
    var acceptFirstMouse: Bool { get }
    func applyResponder()
}

public extension LoomWindowBridge {
    static var routed: LoomWindowBridge {
        func window(_ window: LoomPlatformWindow) -> LoomRoutedWindow? { window as? LoomRoutedWindow }
        var bridge = LoomWindowBridge()
        bridge.inLiveSwiping = { window($0)?.router.isSwiping == true }
        bridge.navigationSwipeBlocked = { window($0)?.router.isSwipeBlocked == true }
        bridge.blocksNavigationSwipe = { host in window(host)?.blocksSwipe?(host) == true }
        bridge.abortSwiping = { window($0)?.router.abortSwipe() }
        bridge.acceptsFirstMouse = { window($0)?.acceptFirstMouse ?? true }
        bridge.ensureSwipeBlocker = { host, blocks in if let window = window(host), window.blocksSwipe == nil { window.blocksSwipe = blocks } }
        bridge.setScrollWheelHandler = { host, owner, action in
            window(host)?.router.setPointer(.scroll, with: owner, priority: .gesture) { ($0 as? LoomPlatformEvent).map(action) == true ? .invoked : .rejected }
        }
        bridge.trackSwipe = { host, view, update in window(host)?.router.track(view) { update($0 as? LoomPlatformEvent) } }
        bridge.removeAllHandlers = { window($0)?.router.removeAll(of: $1) }
        bridge.removeObserver = { window($0)?.router.removeResponder(of: $1) }
        bridge.removeKeyHandler = { window($0)?.router.removeKey($2, of: $1) }
        bridge.setKeyHandler = { host, owner, code, priority, modifiers, action in
            window(host)?.router.setKey(code, with: owner, priority: priority, modifiers: modifiers.map { LoomModifierFlags(rawValue: UInt($0.rawValue)) }) { ($0 as? LoomPlatformEvent).map(action) ?? .rejected }
        }
        bridge.setResponder = { window($0)?.router.setResponder(with: $1, priority: $2, ignoring: LoomWindowRouter.movementKeys, $3) }
        bridge.applyResponderIfNeeded = { window($0)?.applyResponder() }
        return bridge
    }
}

#if LOOM_PORTABLE
extension LoomViewWindow: LoomRoutedWindow {
    public var acceptFirstMouse: Bool { true }

    public func applyResponder() {
        for target in router.responderTargets() {
            guard let target = target() else { continue }
            makeFirstResponder(target)
            return
        }
    }

    public func applyResponder(for event: LoomInputEvent) {
        for target in router.responderTargets(for: event) {
            guard let target = target(), target !== focusTarget else { return }
            if let view = (target as? LoomViewInput)?.view ?? target as? LoomHostView, view.window !== self { continue }
            makeFirstResponder(target)
            return
        }
    }

    public func send(_ event: LoomInputEvent) -> Bool {
        if (self as? LoomPresentedWindow)?.ignoresMouseEvents == true {
            switch event.eventKind {
            case .keyDown, .keyUp, .modifiersChanged, .other: break
            default: return false
            }
        }
        return LoomPortableInput.shared.deliver(event, to: route)
    }

    public func announce(_ event: LoomInputEvent) -> Bool {
        LoomPortableInput.shared.deliver(event) {
            mouseLocationOutsideOfEventStream = $0.locationInWindow
            return router.pointer($0, blocksSwipe: { false })
        }
    }

    private static let longestChain = 8

    private var heldMagnifyView: LoomMagnifyView? {
        (dragTarget as? LoomMagnifyView).flatMap { $0.window === self ? $0 : nil }
    }

    private func route(_ event: LoomInputEvent) -> Bool {
        guard event.eventKind != .keyDown else { return router.key(event, isKeyWindow: { isKeyWindow }) == .invoked || focusedTextInput?.takesKey(event) == true }
        guard event.eventKind != .keyUp else { return false }
        guard event.eventKind != .modifiersChanged else { return router.pointer(event, blocksSwipe: { false }) }
        if event.eventKind == .exited { pointerLeft(at: event.locationInWindow) } else { mouseLocationOutsideOfEventStream = event.locationInWindow }
        let scrolls = event.eventKind == .scroll, swiped = scrolls && router.isSwiping && event.eventPhase != .began
        if event.eventKind == .secondaryDown { router.abortSwipe() }
        if event.eventKind == .primaryDown { dragTarget = nil }
        let taken = router.pointer(event, blocksSwipe: { blocksSwipe?(self) == true }) || swiped || (scrolls && router.isSwiping)
        LoomPointerTracking.track(event, in: self, reportsMoves: !taken)
        if taken { return true }
        if event.eventKind == .primaryDown { router.dropsPress = !(isKeyWindow && LoomPortableInput.shared.isActive) && viewUnder(event)?.takesFirstPress(event) == false }
        if router.dropsPress, [.primaryDown, .primaryDragged, .primaryUp].contains(event.eventKind) { return true }
        if let taken = takesTextPress(event) { return taken }
        let receiver = LoomPointerTracking.receiver(of: event, in: self)
        if event.eventKind == .primaryDragged || event.eventKind == .primaryUp, let held = heldMagnifyView {
            if event.eventKind == .primaryUp { dragTarget = nil }
            return held.takesPointer(event)
        }
        if event.eventKind == .secondaryDown { return receiver?.responderChain.lazy.compactMap { $0 as? LoomView }.first?.takesOffered(event) == true }
        let hit = chain(from: receiver).first { ($0 as? LoomView)?.takesOffered(event) == true }
        if event.eventKind == .primaryDown { LoomPortableInput.shared.pressedText = (hit as? LoomView).flatMap { $0.documentTextInput == nil ? nil : $0 } }
        if hit != nil { return true }
        let taker = sequence(first: receiver, next: { $0?.superview.map(Optional.some) }).first { ($0 as? LoomMagnifyView)?.takesPointer(event) == true } ?? nil
        if event.eventKind == .primaryDown { dragTarget = taker }
        return taker != nil
    }

    private func viewUnder(_ event: LoomInputEvent) -> LoomView? {
        chain(from: root.hitTest(event.locationInWindow)).lazy.compactMap { $0 as? LoomView }.first
    }

    func chain(from hit: LoomHostView?) -> some Sequence<LoomHostView> {
        sequence(state: hit) { next -> LoomHostView? in
            defer { next = next?.chosenResponder }
            return next
        }.prefix(Self.longestChain)
    }
}
#endif
