import Foundation
import LoomCore

typealias KeyEntry = LoomKeyEntry

extension LoomKeyEntry {
    init(_ e: Element) { self.init(text: e.style.text, markers: e.style.markers) }

    static func holds(_ e: Element) -> Bool { e.kind == .keyEntry }

    static func command(_ key: String, modifiers: UInt32) -> Value? {
        let far = modifiers & (4 | 16) != 0, extends = modifiers & 1 != 0
        switch key {
        case "backspace": return command(far ? "deleteToStart" : "deleteBackward")
        case "delete": return command(far ? "deleteToEnd" : "deleteForward")
        case "left": return command(far ? "home" : "left", shift: extends)
        case "right": return command(far ? "end" : "right", shift: extends)
        case "home", "up": return command("home", shift: extends)
        case "end", "down": return command("end", shift: extends)
        case "a": return command("selectAll")
        default: return nil
        }
    }

    static func pointer(_ kind: String, at p: CGPoint, clicks: Int, modifiers: UInt32, wasFocused: Bool) -> Value {
        pointer(kind, at: p, clicks: clicks, shift: modifiers & 1 != 0, wasFocused: wasFocused)
    }
}
