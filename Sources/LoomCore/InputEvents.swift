import Foundation

public enum LoomEventKind: Hashable, Sendable {
    case primaryDown, primaryDragged, primaryUp
    case secondaryDown, secondaryDragged, secondaryUp
    case otherDown, otherDragged, otherUp
    case moved, entered, exited
    case scroll, magnify, smartMagnify, rotate, swipe
    case keyDown, keyUp, modifiersChanged, pressure
    case other
}

public protocol LoomInputEvent: AnyObject {
    var eventKind: LoomEventKind { get }
    var eventWindow: LoomHostWindow? { get }
    var eventPhase: LoomEventPhase { get }
    var eventMomentum: LoomEventPhase { get }
    var eventModifiers: LoomModifierFlags { get }
    var rawScrollDelta: (x: Double, y: Double, count: Int) { get }
    var timestamp: TimeInterval { get }
    var locationInWindow: CGPoint { get }
    var eventNumber: Int { get }
    var clickCount: Int { get }
    var deltaX: CGFloat { get }
    var deltaY: CGFloat { get }
    var scrollingDeltaX: CGFloat { get }
    var scrollingDeltaY: CGFloat { get }
    var hasPreciseScrollingDeltas: Bool { get }
    var isDirectionInvertedFromDevice: Bool { get }
    var magnification: CGFloat { get }
    var rotation: Float { get }
    var keyCode: UInt16 { get }
    var isARepeat: Bool { get }
    var characters: String? { get }
    var charactersIgnoringModifiers: String? { get }
}

open class LoomForwardedEvent: LoomInputEvent {
    public let source: LoomInputEvent
    public init(_ source: LoomInputEvent) { self.source = source }

    public var eventKind: LoomEventKind { source.eventKind }
    public var eventWindow: LoomHostWindow? { source.eventWindow }
    public var eventPhase: LoomEventPhase { source.eventPhase }
    public var eventMomentum: LoomEventPhase { source.eventMomentum }
    public var eventModifiers: LoomModifierFlags { source.eventModifiers }
    public var rawScrollDelta: (x: Double, y: Double, count: Int) { source.rawScrollDelta }
    public var timestamp: TimeInterval { source.timestamp }
    public var locationInWindow: CGPoint { source.locationInWindow }
    public var eventNumber: Int { source.eventNumber }
    public var clickCount: Int { source.clickCount }
    public var deltaX: CGFloat { source.deltaX }
    public var deltaY: CGFloat { source.deltaY }
    public var scrollingDeltaX: CGFloat { source.scrollingDeltaX }
    public var scrollingDeltaY: CGFloat { source.scrollingDeltaY }
    public var hasPreciseScrollingDeltas: Bool { source.hasPreciseScrollingDeltas }
    public var isDirectionInvertedFromDevice: Bool { source.isDirectionInvertedFromDevice }
    public var magnification: CGFloat { source.magnification }
    public var rotation: Float { source.rotation }
    public var keyCode: UInt16 { source.keyCode }
    public var isARepeat: Bool { source.isARepeat }
    public var characters: String? { source.characters }
    public var charactersIgnoringModifiers: String? { source.charactersIgnoringModifiers }
}

public struct LoomPointerCapture {
    public var lock: () -> Void
    public var unlock: () -> Void

    public init(lock: @escaping () -> Void, unlock: @escaping () -> Void) {
        self.lock = lock
        self.unlock = unlock
    }
}

public protocol LoomInputHost {
    var modifiers: LoomModifierFlags { get }
    var isActive: Bool { get }
    var eventTime: TimeInterval { get }
    var reducesMotion: Bool { get }
    var reducesTransparency: Bool { get }
    func onAccessibilityChange(_ action: @escaping () -> Void) -> LoomEventMonitor
    func hasModal(over window: LoomHostWindow) -> Bool
    func capturePointer(in window: LoomHostWindow, lost: @escaping () -> Void) -> LoomEventMonitor
    func onDeactivation(_ action: @escaping () -> Void) -> LoomEventMonitor
    func onKeyLoss(of window: LoomHostWindow, _ action: @escaping () -> Void) -> LoomEventMonitor
    func monitor(_ kinds: Set<LoomEventKind>, _ consumes: @escaping (LoomInputEvent) -> Bool) -> LoomEventMonitor
}

public extension LoomInputHost {
    var eventTime: TimeInterval { LoomHostClock.now }
}

public enum LoomKeyNames {
    private static let digits: [UInt16: Int] = [29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9, 82: 0, 83: 1, 84: 2, 85: 3, 86: 4, 87: 5, 88: 6, 89: 7, 91: 8, 92: 9]

    public static let otherLetter = UInt16.max - 1

    private static let codes: [String: UInt16] = {
        var codes: [String: UInt16] = ["left": 123, "right": 124, "down": 125, "up": 126, "escape": 53, "pageup": 116, "pagedown": 121, "home": 115, "end": 119,
                                       "enter": 36, "backspace": 51, "delete": 117, "space": 49, "tab": 48, "-": 27, "=": 24, "[": 33, "]": 30, ",": 43, ".": 47, "/": 44, ";": 41, "'": 39, "`": 50, "\\": 42]
        for (index, letter) in "asdfhgzxcv bqweryt123465=97-80]ou[ip lj'k;\\,/nm.".enumerated() where letter.isLetter || letter.isNumber { codes[String(letter)] = UInt16(index) }
        return codes
    }()

    public static func code(of name: String) -> UInt16? { codes[name] }
    public static func digit(_ keyCode: UInt16) -> Int? { digits[keyCode] }

    public static func navigation(_ keyCode: UInt16) -> String? {
        switch keyCode {
        case 123: return "left"
        case 124: return "right"
        case 125: return "down"
        case 126: return "up"
        case 53: return "escape"
        case 116: return "pageUp"
        case 121: return "pageDown"
        case 115: return "home"
        case 119: return "end"
        case 36, 76: return "return"
        case 51: return "delete"
        case 117: return "forwardDelete"
        case 49: return "space"
        default: return nil
        }
    }

    public static func label(_ text: String) -> String {
        #if os(macOS) || os(iOS)
        return text
        #else
        return controlLabel(text)
        #endif
    }

    static func controlLabel(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0x2190...0x23FF).contains($0.value) }) else { return text }
        let modifiers: [(symbols: String, name: String)] = [("⌘⌃", "Ctrl"), ("⌥", "Alt"), ("⇧", "Shift")]
        let keys: [Character: String] = ["↩": "Enter", "⌤": "Enter", "⌫": "Backspace", "⌦": "Delete", "⎋": "Esc", "⇥": "Tab", "⎵": "Space", "⇪": "Caps Lock", "⇞": "Page Up", "⇟": "Page Down", "↖": "Home", "↘": "End"]
        var label = "", rest = Substring(text)
        while let character = rest.first {
            let held = rest.prefix { symbol in modifiers.contains { $0.symbols.contains(symbol) } }
            guard !held.isEmpty else {
                label += keys[character] ?? String(character)
                rest = rest.dropFirst()
                continue
            }
            rest = rest.dropFirst(held.count)
            label += modifiers.filter { held.contains(where: $0.symbols.contains) }.map(\.name).joined(separator: "+")
            guard let key = rest.first, !key.isWhitespace, key != "+" || rest.count == 1, key != "," || rest.dropFirst().first?.isWhitespace != true else { continue }
            label += "+"
        }
        return label
    }

    public static func shortcut(_ keyCode: UInt16, characters: String?, modifiers: LoomModifierFlags) -> String? {
        if keyCode == 48 { return "tab" }
        guard !modifiers.isDisjoint(with: [.control, .command]) else { return nil }
        guard let characters = characters?.lowercased(), characters.count == 1, let scalar = characters.unicodeScalars.first,
              ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) else {
            return modifiers.contains(.shift) ? digit(keyCode).map { "\($0)" } : nil
        }
        return characters
    }
}

public enum LoomHostClock {
    public static var now: TimeInterval { TimeInterval(LoomTraceClock.uptimeNanoseconds()) / 1_000_000_000 }
}
