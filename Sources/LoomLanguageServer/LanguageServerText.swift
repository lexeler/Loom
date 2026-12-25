import Foundation

struct LoomServerText {
    static let maxUnits = 4 << 20
    private(set) var text: String
    private var lineStarts: [Int] = [0]
    private var lineEnds: [Int] = []
    private(set) var count = 0

    init(_ text: String) {
        self.text = text
        index()
    }

    private mutating func index() {
        lineStarts = [0]
        lineEnds = []
        var offset = 0, previous: UInt8 = 0
        for byte in text.utf8 {
            switch byte {
            case 0x0A:
                if previous == 0x0D {
                    lineStarts[lineStarts.count - 1] = offset + 1
                } else {
                    lineEnds.append(offset)
                    lineStarts.append(offset + 1)
                }
                offset += 1
            case 0x0D:
                lineEnds.append(offset)
                lineStarts.append(offset + 1)
                offset += 1
            case 0x80..<0xC0: break
            case 0xF0...: offset += 2
            default: offset += 1
            }
            previous = byte
        }
        lineEnds.append(offset)
        count = offset
    }

    func offset(_ position: Any?) -> Int? {
        guard let position = position as? [String: Any], let line = Self.integer(position["line"]), let character = Self.integer(position["character"]), line >= 0, character >= 0 else { return nil }
        guard line < lineStarts.count else { return count }
        return character < lineEnds[line] - lineStarts[line] ? lineStarts[line] + character : lineEnds[line]
    }

    func position(_ offset: Int) -> [String: Any] {
        var low = 0, high = lineStarts.count
        while low + 1 < high {
            let middle = (low + high) / 2
            if lineStarts[middle] <= offset { low = middle } else { high = middle }
        }
        return ["line": low, "character": min(max(0, offset), lineEnds[low]) - lineStarts[low]]
    }

    func range(_ range: Range<Int>) -> [String: Any] {
        ["start": position(range.lowerBound), "end": position(range.upperBound)]
    }

    func range(_ range: NSRange) -> [String: Any] {
        self.range(range.location..<max(range.location, NSMaxRange(range)))
    }

    mutating func apply(_ change: [String: Any]) -> Bool {
        guard let new = change["text"] as? String else { return false }
        guard let range = change["range"] as? [String: Any] else {
            text = new
            index()
            return true
        }
        guard let start = offset(range["start"]), let end = offset(range["end"]), start <= end else { return false }
        let units = text.utf16
        let from = units.index(units.startIndex, offsetBy: start), to = units.index(from, offsetBy: end - start)
        if let first = from.samePosition(in: text.unicodeScalars), let last = to.samePosition(in: text.unicodeScalars) {
            text.unicodeScalars.replaceSubrange(first..<last, with: new.unicodeScalars)
            if updateIndex(start: start, end: end, replacement: new) { return true }
        } else {
            text = String(decoding: Array(units[..<from]) + Array(new.utf16) + Array(units[to...]), as: UTF16.self)
        }
        index()
        return true
    }

    private mutating func updateIndex(start: Int, end: Int, replacement: String) -> Bool {
        var low = 0, high = lineStarts.count
        while low + 1 < high {
            let middle = (low + high) / 2
            if lineStarts[middle] <= start { low = middle } else { high = middle }
        }
        guard start >= lineStarts[low], end <= lineEnds[low],
              !replacement.utf8.contains(where: { $0 == 0x0A || $0 == 0x0D }) else { return false }
        let delta = replacement.utf16.count - (end - start)
        guard lineEnds[low] - lineStarts[low] + delta > 0 else { return false }

        count += delta
        lineEnds[low] += delta
        if delta != 0 {
            for line in (low + 1)..<lineStarts.count {
                lineStarts[line] += delta
                lineEnds[line] += delta
            }
        }
        return true
    }

    static func integer(_ value: Any?) -> Int? {
        if let value = value as? Int { return value }
        return (value as? Double).flatMap { Int(exactly: $0) }
    }
}
