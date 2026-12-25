import Foundation
import LoomCore

protocol LoomOpeningPressSource: AnyObject {
    var openingPressWindow: LoomHostWindow? { get }
    var openingPressInput: LoomInputHost { get }
    func openingPressDidPresent()
    func openingPressDidFinish(at screenPoint: CGPoint?)
}

final class LoomOpeningPress {
    private static var dispatching: LoomOpeningPress?
    private static var tracking: LoomOpeningPress?

    let event: LoomInputEvent
    private weak var source: LoomOpeningPressSource?
    private weak var window: LoomHostWindow?
    private let start: CGPoint
    private var dragged = false
    private var isProtected = false
    private var monitor: LoomEventMonitor?
    private var deactivation: LoomEventMonitor?
    var onRelease: ((CGPoint, Bool) -> Void)?

    private init(event: LoomInputEvent, source: LoomOpeningPressSource, window: LoomHostWindow) {
        self.event = event
        self.source = source
        self.window = window
        self.start = window.convertPoint(toScreen: event.locationInWindow)
    }

    static func dispatch(_ event: LoomInputEvent, from source: LoomOpeningPressSource, activate: () -> Void) {
        let previous = dispatching
        tracking?.finish(at: nil)
        let press = source.openingPressWindow.map { LoomOpeningPress(event: event, source: source, window: $0) }
        tracking = press
        dispatching = press
        press?.install(source.openingPressInput)
        defer { dispatching = previous }
        activate()
    }

    static func current(in window: LoomHostWindow?, event: LoomInputEvent? = nil) -> LoomOpeningPress? {
        guard let window, let press = tracking, press.window === window else { return nil }
        if press === dispatching { return press }
        if let event, press.isOpeningDown(event) { return press }
        return nil
    }

    static var isHeld: Bool { tracking != nil }

    static func cancel() { tracking?.finish(at: nil) }

    static func event(for source: LoomOpeningPressSource) -> LoomInputEvent? {
        guard let press = tracking, press.source === source, press.window === source.openingPressWindow else { return nil }
        return press.event
    }

    static func consume(_ event: LoomInputEvent, from source: LoomOpeningPressSource) -> Bool {
        guard let press = tracking, press.source === source else { return false }
        return press.consume(event)
    }

    private func install(_ input: LoomInputHost) {
        monitor = input.monitor([.primaryDown, .primaryDragged, .primaryUp]) { [weak self] event in
            self?.consume(event) == true
        }
        deactivation = input.onDeactivation { [weak self] in self?.finish(at: nil) }
    }

    func protect() {
        guard !isProtected else { return }
        isProtected = true
        source?.openingPressDidPresent()
    }

    private func isOpeningDown(_ event: LoomInputEvent) -> Bool {
        event.eventKind == .primaryDown && event.timestamp == self.event.timestamp && event.eventNumber == self.event.eventNumber
    }

    func consume(_ event: LoomInputEvent) -> Bool {
        guard monitor != nil, event.timestamp >= self.event.timestamp else { return false }
        switch event.eventKind {
        case .primaryDown:
            if isOpeningDown(event) { return isProtected }
            finish(at: nil)
            return false
        case .primaryDragged:
            let point = screenPoint(of: event)
            dragged = dragged || hypot(point.x - start.x, point.y - start.y) >= 3
            return isProtected
        case .primaryUp:
            let consumed = isProtected
            finish(at: consumed ? screenPoint(of: event) : nil)
            return consumed
        default:
            return false
        }
    }

    private func screenPoint(of event: LoomInputEvent) -> CGPoint {
        event.eventWindow?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
    }

    private func finish(at point: CGPoint?) {
        if Self.tracking === self { Self.tracking = nil }
        monitor?.cancel()
        monitor = nil
        deactivation?.cancel()
        deactivation = nil
        let release = onRelease
        onRelease = nil
        if isProtected { source?.openingPressDidFinish(at: point) }
        if let point { release?(point, dragged) }
    }
}

extension LoomView: LoomOpeningPressSource {
    var openingPressWindow: LoomHostWindow? { window }
    var openingPressInput: LoomInputHost { LoomView.input }
}

public extension LoomView {
    var pressTapEvent: LoomInputEvent? { LoomOpeningPress.event(for: self) }

    static func protectOpeningPress(in window: LoomHostWindow?) { LoomOpeningPress.current(in: window)?.protect() }
}

#if LOOM_PORTABLE
extension LoomView {
    func openingPressDidPresent() { surface.openingPressDidPresent() }

    func openingPressDidFinish(at screenPoint: CGPoint?) {
        surface.openingPressDidFinish(at: screenPoint.flatMap { point in window.map { convert($0.convertPoint(fromScreen: point), from: nil) } })
    }
}

@_spi(LoomDesktop) extension LoomView {
    public func tapOnPress(_ activate: () -> Void) {
        guard let event = LoomPortableInput.shared.currentEvent, event.eventKind == .primaryDown else { return activate() }
        LoomOpeningPress.dispatch(event, from: self, activate: activate)
    }

    public static var holdsOpeningPress: Bool { LoomOpeningPress.isHeld }
    public static func cancelOpeningPress() { LoomOpeningPress.cancel() }
}
#endif
