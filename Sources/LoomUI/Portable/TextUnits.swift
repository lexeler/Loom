import Foundation

enum TextUnits {
    static func word(in string: NSString, at startIndex: Int) -> NSRange? {
        let alphanumerics = CharacterSet.alphanumerics
        func isWordUnit(_ unit: unichar) -> Bool {
            let scalar = Unicode.Scalar(unit) ?? "\u{FFFD}"
            return scalar == "_" || scalar == "\u{FFFD}" || alphanumerics.contains(scalar)
        }

        let initial = string.character(at: startIndex)
        let single = NSRange(location: startIndex, length: 1)
        guard isWordUnit(initial) else { return single }
        if Unicode.Scalar(initial) == nil, string.substring(with: single).isEmpty { return nil }

        var first = startIndex
        var end = startIndex + 1
        let length = string.length
        while first > 0, isWordUnit(string.character(at: first - 1)) { first -= 1 }
        while end < length, isWordUnit(string.character(at: end)) { end += 1 }
        return NSRange(location: first, length: end - first)
    }

    static func paragraph(in string: NSString, at startIndex: Int) -> NSRange {
        let length = string.length
        let lineFeed: unichar = 0x0A
        let start = min(max(startIndex, 0), length)
        guard start < length else { return NSRange(location: length, length: 0) }
        if string.character(at: start) == lineFeed {
            return NSRange(location: start + 1, length: 0)
        }

        var first = start
        while first > 0, string.character(at: first - 1) != lineFeed { first -= 1 }
        var end = start + 1
        while end < length, string.character(at: end) != lineFeed { end += 1 }
        return NSRange(location: first, length: end - first)
    }
}
