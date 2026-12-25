import LoomCore

public enum HostKeystroke {
    public static func name(_ text: String) -> String {
        guard let chord = LoomKeyChord(text) else { return text }
        let held: [(LoomModifierFlags, String)] = [(.control, "ctrl"), (.option, "alt"), (.shift, "shift"), (.command, "cmd")]
        return (held.filter { chord.modifiers.contains($0.0) }.map(\.1) + [key(chord.key)]).joined(separator: "-")
    }

    static func key(_ name: String) -> String {
        switch name {
        case "return": return "enter"
        case "delete": return "backspace"
        case "forwarddelete": return "delete"
        default: return name
        }
    }
}
