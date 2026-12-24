import Foundation

public enum HostKeys {
    public static func code(of name: String) -> UInt16? { codes[name] }

    public static func characters(of name: String, typed text: String) -> String? {
        if let special = specials[name] { return special }
        if !text.isEmpty { return text }
        return name.unicodeScalars.count == 1 ? name : nil
    }

    public static func charactersIgnoringModifiers(of name: String, typed text: String) -> String? {
        if let special = specials[name] { return special }
        if name.unicodeScalars.count == 1 { return name }
        return text.isEmpty ? nil : text
    }

    private static let codes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "enter": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50, "backspace": 51, "escape": 53,
        "f5": 96, "f6": 97, "f7": 98, "f3": 99, "f8": 100, "f9": 101, "f11": 103, "f13": 105, "f16": 106, "f14": 107, "f10": 109,
        "f12": 111, "f15": 113, "insert": 114, "home": 115, "pageup": 116, "delete": 117, "f4": 118, "end": 119, "f2": 120,
        "pagedown": 121, "f1": 122, "left": 123, "right": 124, "down": 125, "up": 126, "f17": 64, "f18": 79, "f19": 80, "f20": 90,
    ]

    private static let specials: [String: String] = [
        "enter": "\r", "tab": "\t", "space": " ", "escape": "\u{1B}", "backspace": "\u{7F}",
        "up": "\u{F700}", "down": "\u{F701}", "left": "\u{F702}", "right": "\u{F703}",
        "f1": "\u{F704}", "f2": "\u{F705}", "f3": "\u{F706}", "f4": "\u{F707}", "f5": "\u{F708}", "f6": "\u{F709}",
        "f7": "\u{F70A}", "f8": "\u{F70B}", "f9": "\u{F70C}", "f10": "\u{F70D}", "f11": "\u{F70E}", "f12": "\u{F70F}",
        "f13": "\u{F710}", "f14": "\u{F711}", "f15": "\u{F712}", "f16": "\u{F713}", "f17": "\u{F714}", "f18": "\u{F715}",
        "f19": "\u{F716}", "f20": "\u{F717}", "insert": "\u{F727}", "delete": "\u{F728}", "home": "\u{F729}", "end": "\u{F72B}",
        "pageup": "\u{F72C}", "pagedown": "\u{F72D}",
    ]
}
