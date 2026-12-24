import Foundation
import PlatformServices

public struct HostInputPlace: Equatable {
    public var origin: CGPoint
    public var size: CGSize
    public var scale: CGFloat

    public init(origin: CGPoint, size: CGSize, scale: CGFloat = 1) {
        self.origin = origin
        self.size = size
        self.scale = scale
    }
}

public enum HostPointerAction: Equatable {
    case moved(held: Int?)
    case pressed(button: Int)
    case released(button: Int)
    case left

    var isRelease: Bool { if case .released = self { return true } else { return false } }
}

public enum HostKeyAction: Equatable {
    case down(isRepeat: Bool)
    case up
    case modifiersChanged
}

public final class HostInputEvents {
    private final class Monitor {
        let mask: UInt64
        var handler: ((PlatformInputEvent) -> PlatformInputEvent?)?

        init(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) {
            self.mask = mask
            self.handler = handler
        }
    }

    private struct LastScroll {
        weak var window: AnyObject?
        var location: CGPoint
        var modifiers: UInt32
        var isPrecise: Bool
    }

    private static let buttonLimit = 8
    private static let screenMemory: TimeInterval = 1
    private static let pointerKinds: [PlatformEventKind: Int] = [
        .mouseDown: 0, .mouseUp: 0, .mouseDragged: 0, .rightMouseDown: 1, .rightMouseUp: 1, .rightMouseDragged: 1,
        .otherMouseDown: 2, .otherMouseUp: 2, .otherMouseDragged: 2, .mouseMoved: 0, .mouseEntered: 0, .mouseExited: 0,
    ]

    private let lock = NSLock()
    private let screenTop: () -> CGFloat?
    private let mainOrigin: () -> CGPoint
    private let knowsWindowPlaces: Bool
    private let frameOnScreen: ((HostInputPlace) -> CGRect?)?
    private let observeScreens: ((@escaping () -> Void) -> PlatformObservation?)?
    private var cachedScreens: (top: CGFloat?, origin: CGPoint, at: TimeInterval)?
    private var stack: [DesktopInputEvent] = []
    private var monitors: [Monitor] = []
    private var pressed = 0
    private var lastPointer: (point: CGPoint, place: HostInputPlace)?
    private var screensWatch: PlatformObservation?
    private var isWatchingScreens = false
    private var sawPointer = false
    private weak var hoverWindow: AnyObject?
    private var isInside = false
    private var windowLocation = CGPoint.zero
    private var scrollPhase = PlatformScrollPhase.none
    private var lastScroll: LastScroll?

    public init(screenTop: @escaping () -> CGFloat? = { nil }, mainOrigin: @escaping () -> CGPoint = { .zero }, knowsWindowPlaces: Bool = true,
                frameOnScreen: ((HostInputPlace) -> CGRect?)? = nil, observeScreens: ((@escaping () -> Void) -> PlatformObservation?)? = nil) {
        self.screenTop = screenTop
        self.mainOrigin = mainOrigin
        self.knowsWindowPlaces = knowsWindowPlaces
        self.frameOnScreen = frameOnScreen
        self.observeScreens = observeScreens
    }

    public var isPlaceKnown: Bool { knowsWindowPlaces }

    public var currentEvent: DesktopInputEvent? { lock.withLock { stack.last } }

    public var mouseLocation: CGPoint? {
        guard let last = lock.withLock({ lastPointer }) else { return nil }
        return screenPoint(last.point, in: last.place)
    }

    public var pressedMouseButtons: Int? { lock.withLock { sawPointer ? pressed : nil } }

    public var monitorCount: Int { lock.withLock { monitors.count } }

    public func screensChanged() {
        lock.withLock { cachedScreens = nil }
    }

    public func focusLost() {
        lock.withLock { pressed = 0 }
    }

    public func pressCancelled() {
        lock.withLock { pressed = 0 }
    }

    public func windowClosed(_ window: AnyObject) {
        lock.withLock {
            guard hoverWindow === window else { return }
            hoverWindow = nil
            isInside = false
            pressed = 0
        }
    }

    public func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation? {
        guard mask != 0 else { return nil }
        let monitor = Monitor(mask: mask, handler: handler)
        lock.withLock { monitors.append(monitor) }
        return PlatformBlockObservation { [weak self] in self?.remove(monitor) }
    }

    public func pointerEvent(_ kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? {
        guard let button = Self.pointerKinds[kind] else { return nil }
        return DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: window, clickCount: 1, location: point, buttonNumber: button)
    }

    @discardableResult
    public func deliver(_ event: DesktopInputEvent, handle: () -> Void) -> Bool {
        let swallowed = begin(event)
        defer { end() }
        guard !swallowed else { return false }
        handle()
        return true
    }

    public func begin(_ event: DesktopInputEvent) -> Bool {
        let held = lock.withLock {
            stack.append(event)
            return monitors
        }
        var current = event
        for monitor in held where current.typeMask & monitor.mask != 0 {
            guard let handler = lock.withLock({ monitor.handler }) else { continue }
            guard let replacement = handler(current) else { return true }
            guard let next = replacement as? DesktopInputEvent, next !== current else { continue }
            current = next
            lock.withLock { stack[stack.count - 1] = next }
        }
        return false
    }

    public func end() {
        lock.withLock { _ = stack.popLast() }
    }

    public func pointer(_ action: HostPointerAction, at point: CGPoint, clicks: Int, modifiers: UInt32, in window: AnyObject?, place: HostInputPlace, handle: () -> Void) {
        watchScreens()
        let local = windowPoint(point, in: place)
        let (button, entering) = lock.withLock { () -> (Int, Bool) in
            sawPointer = true
            lastPointer = (point, place)
            windowLocation = local
            var button = 0
            switch action {
            case let .pressed(number):
                button = Self.clamped(number)
                pressed |= 1 << button
            case let .released(number):
                button = Self.clamped(number)
                pressed &= ~(1 << button)
            case let .moved(held):
                if let held {
                    button = Self.clamped(held)
                    pressed |= 1 << button
                } else {
                    pressed = 0
                }
            case .left:
                break
            }
            let dragging = { if case let .moved(held) = action { return held != nil } else { return false } }()
            let entering = { if case .moved = action { return !dragging && !(isInside && hoverWindow === window) } else { return false } }()
            if action == .left {
                isInside = false
            } else if !isInside && (dragging || action.isRelease) {
                hoverWindow = window
            } else {
                (isInside, hoverWindow) = (true, window)
            }
            return (button, entering)
        }
        let flags = DesktopKeyModifiers(rawValue: modifiers & 0xF)
        let target = window as? PlatformWindow
        func make(_ kind: PlatformEventKind, clicks: Int = 0) -> DesktopInputEvent {
            DesktopInputEvent(typeMask: kind.mask, kind: kind, hostWindow: target, clickCount: clicks, modifiers: flags, location: local, buttonNumber: button)
        }
        if entering { deliver(make(.mouseEntered)) {} }
        switch action {
        case let .pressed(number): deliver(make(Self.kind(of: number, down: true), clicks: max(1, clicks)), handle: handle)
        case let .released(number): deliver(make(Self.kind(of: number, down: false), clicks: max(1, clicks)), handle: handle)
        case let .moved(held): deliver(make(held.map { Self.kind(of: $0, dragged: true) } ?? .mouseMoved), handle: handle)
        case .left: deliver(make(.mouseExited), handle: handle)
        }
    }

    public func scroll(at point: CGPoint, deltaX: Double, deltaY: Double, isPrecise: Bool, modifiers: UInt32, in window: AnyObject?, place: HostInputPlace, handle: () -> Void) {
        watchScreens()
        let local = windowPoint(point, in: place)
        let phase = lock.withLock { () -> PlatformScrollPhase in
            sawPointer = true
            lastPointer = (point, place)
            windowLocation = local
            lastScroll = LastScroll(window: window, location: local, modifiers: modifiers, isPrecise: isPrecise)
            guard isPrecise else { return .none }
            defer { scrollPhase = .active }
            return scrollPhase == .began ? .began : .active
        }
        deliver(scrollEvent(window, local, deltaX, deltaY, isPrecise, modifiers, phase), handle: handle)
    }

    public func scrollStarted() {
        lock.withLock { scrollPhase = .began }
    }

    public func scrollEnded(cancelled: Bool) {
        let last = lock.withLock { () -> LastScroll? in
            scrollPhase = .none
            return lastScroll.flatMap { $0.isPrecise ? $0 : nil }
        }
        guard let last else { return }
        deliver(scrollEvent(last.window, last.location, 0, 0, true, last.modifiers, cancelled ? .cancelled : .ended)) {}
    }

    public func beginKey(_ action: HostKeyAction, key: String, text: String, modifiers: UInt32, in window: AnyObject?) -> Bool {
        let kind: PlatformEventKind
        var isRepeat = false
        switch action {
        case let .down(repeated):
            kind = .keyDown
            isRepeat = repeated
        case .up: kind = .keyUp
        case .modifiersChanged: kind = .modifiersChanged
        }
        let isKey = kind != .modifiersChanged
        let code = isKey ? HostKeys.code(of: key) : nil
        let location = lock.withLock { hoverWindow === window ? windowLocation : .zero }
        let event = DesktopInputEvent(
            typeMask: kind.mask, kind: kind, hostWindow: window as? PlatformWindow, isARepeat: isRepeat,
            characters: isKey ? HostKeys.characters(of: key, typed: text) : nil,
            charactersIgnoringModifiers: isKey ? HostKeys.charactersIgnoringModifiers(of: key, typed: text) : nil,
            keyCode: UInt32(code ?? 0), keyPress: code, modifiers: DesktopKeyModifiers(rawValue: modifiers & 0xF), location: location)
        return begin(event)
    }

    private func scrollEvent(_ window: AnyObject?, _ location: CGPoint, _ deltaX: Double, _ deltaY: Double, _ isPrecise: Bool, _ modifiers: UInt32, _ phase: PlatformScrollPhase) -> DesktopInputEvent {
        DesktopInputEvent(
            typeMask: PlatformEventKind.scroll.mask, kind: .scroll, hostWindow: window as? PlatformWindow,
            scrollingDeltaX: CGFloat(deltaX), scrollingDeltaY: CGFloat(deltaY), hasPreciseScrollingDeltas: isPrecise,
            modifiers: DesktopKeyModifiers(rawValue: modifiers & 0xF), location: location,
            scrollPhase: phase, deltaX: CGFloat(deltaX), deltaY: CGFloat(deltaY))
    }

    private func remove(_ monitor: Monitor) {
        let removed = lock.withLock { () -> ((PlatformInputEvent) -> PlatformInputEvent?)? in
            monitors.removeAll { $0 === monitor }
            defer { monitor.handler = nil }
            return monitor.handler
        }
        withExtendedLifetime(removed) {}
    }

    private func windowPoint(_ point: CGPoint, in place: HostInputPlace) -> CGPoint {
        CGPoint(x: point.x, y: place.size.height - point.y)
    }

    private func screenPoint(_ point: CGPoint, in place: HostInputPlace) -> CGPoint {
        watchScreens()
        if knowsWindowPlaces, let frame = frameOnScreen?(place) { return CGPoint(x: frame.minX + point.x, y: frame.maxY - point.y) }
        let screens = mainScreen()
        let origin = knowsWindowPlaces ? CGPoint(x: place.origin.x - screens.origin.x, y: place.origin.y - screens.origin.y) : .zero
        let top = screens.top ?? origin.y + place.size.height
        return CGPoint(x: origin.x + point.x, y: top - origin.y - point.y)
    }

    private func mainScreen() -> (top: CGFloat?, origin: CGPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        let known = lock.withLock { cachedScreens.flatMap { now - $0.at < Self.screenMemory ? $0 : nil } }
        if let known { return (known.top, known.origin) }
        let found = (top: screenTop(), origin: mainOrigin())
        lock.withLock { cachedScreens = (found.top, found.origin, now) }
        return found
    }

    private func watchScreens() {
        let first = lock.withLock { () -> Bool in
            defer { isWatchingScreens = true }
            return !isWatchingScreens
        }
        guard first, let observeScreens else { return }
        let watch = observeScreens { [weak self] in self?.screensChanged() }
        lock.withLock { screensWatch = watch }
    }

    private static func clamped(_ button: Int) -> Int { min(max(0, button), buttonLimit - 1) }

    private static func kind(of button: Int, down: Bool) -> PlatformEventKind {
        switch clamped(button) {
        case 0: return down ? .mouseDown : .mouseUp
        case 1: return down ? .rightMouseDown : .rightMouseUp
        default: return down ? .otherMouseDown : .otherMouseUp
        }
    }

    private static func kind(of button: Int, dragged: Bool) -> PlatformEventKind {
        switch clamped(button) {
        case 0: return .mouseDragged
        case 1: return .rightMouseDragged
        default: return .otherMouseDragged
        }
    }
}
