import CLoomHost
import Foundation
#if LOOM_PLATFORM_SERVICES
import HostInput
import PlatformServices
#endif

extension Desktop {
    #if LOOM_PLATFORM_SERVICES
    static var inputEvents: HostInputEvents? { (Platform.current.input as? HostInput)?.events }

    private static var eventWindow: AnyObject { window.stage?.window ?? window }

    private static var eventPlace: HostInputPlace {
        HostInputPlace(origin: window.place?.frame.origin ?? .zero, size: window.size, scale: window.scale)
    }

    static func routePointer(_ kind: UInt32, _ x: Float, _ y: Float, _ button: UInt32, _ clicks: UInt32, _ modifiers: UInt32, _ handle: () -> Void) {
        guard let events = inputEvents else { return handle() }
        let action: HostPointerAction
        switch kind {
        case 0: action = .moved(held: button == 0 ? nil : Int(button) - 1)
        case 1: action = .pressed(button: Int(button))
        case 2: action = .released(button: Int(button))
        case 3: action = .left
        case 4:
            events.pressCancelled()
            return handle()
        default: return handle()
        }
        events.pointer(action, at: CGPoint(x: Double(x), y: Double(y)), clicks: Int(clicks), modifiers: modifiers, in: eventWindow, place: eventPlace, handle: handle)
    }

    static func routeScroll(_ x: Float, _ y: Float, _ dx: Float, _ dy: Float, _ precise: Bool, _ handle: () -> Void) {
        guard let events = inputEvents else { return handle() }
        events.scroll(at: CGPoint(x: Double(x), y: Double(y)), deltaX: Double(dx), deltaY: Double(dy), isPrecise: precise,
                      modifiers: loom_host_scroll_modifiers(), in: eventWindow, place: eventPlace, handle: handle)
    }

    static func scrollStarted() { inputEvents?.scrollStarted() }

    static func scrollEnded(cancelled: Bool) { inputEvents?.scrollEnded(cancelled: cancelled) }

    static func windowEnded(_ ended: HostWindow) { inputEvents?.windowClosed(ended.stage?.window ?? ended) }

    static func focusLost() { inputEvents?.focusLost() }

    static func beginKey(_ kind: UInt32, _ key: String, _ text: String, _ modifiers: UInt32, _ repeated: Bool) -> Bool {
        guard let events = inputEvents else { return false }
        let action: HostKeyAction = kind == 0 ? .down(isRepeat: repeated) : kind == 1 ? .up : .modifiersChanged
        return events.beginKey(action, key: key, text: text, modifiers: modifiers, in: eventWindow)
    }

    static func listenToInput() {
        loom_host_on_input({ kind, key, text, modifiers, repeated in
            Desktop.beginKey(kind, String(cString: key), String(cString: text), modifiers, repeated)
        }, { Desktop.inputEvents?.end() }, { Desktop.focusLost() })
    }
    #else
    static func routePointer(_ kind: UInt32, _ x: Float, _ y: Float, _ button: UInt32, _ clicks: UInt32, _ modifiers: UInt32, _ handle: () -> Void) { handle() }
    static func routeScroll(_ x: Float, _ y: Float, _ dx: Float, _ dy: Float, _ precise: Bool, _ handle: () -> Void) { handle() }
    static func scrollStarted() {}
    static func scrollEnded(cancelled: Bool) {}
    static func windowEnded(_ ended: HostWindow) {}
    static func focusLost() {}
    static func listenToInput() {}
    #endif
}
