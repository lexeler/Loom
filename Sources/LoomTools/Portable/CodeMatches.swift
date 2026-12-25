import Foundation

struct CodeMatches {
    static let limit = 5000

    let query: String
    private(set) var ranges: [NSRange] = []

    init(_ query: String, in buffer: CodeBuffer) {
        self.query = query
        ranges = Self.ranges(of: query, in: buffer.text, from: 0, to: buffer.length)
    }

    mutating func replace(_ change: CodeChange, in buffer: CodeBuffer) {
        guard ranges.count < Self.limit, !query.utf16.contains(10) else { return self = CodeMatches(query, in: buffer) }
        let lines = buffer.lines, last = lines.line(forOffset: change.location + change.inserted), delta = change.inserted - change.removed
        let start = lines.offset(forLine: lines.line(forOffset: change.location)), end = last < lines.lineCount ? lines.offset(forLine: last + 1) : buffer.length
        let first = ranges.firstPosition { $0.location >= start }, next = ranges.firstPosition { $0.location >= end - delta }
        let found = Self.ranges(of: query, in: buffer.text, from: start, to: end)
        ranges.replaceSubrange(first..<next, with: found)
        if delta != 0 { for index in (first + found.count)..<ranges.count { ranges[index].location += delta } }
        if ranges.count > Self.limit { ranges.removeLast(ranges.count - Self.limit) }
    }

    private static func ranges(of query: String, in text: String, from start: Int, to end: Int) -> [NSRange] {
        let text = text as NSString
        var found: [NSRange] = [], start = start
        while !query.isEmpty, found.count < limit {
            let range = text.range(of: query, options: .caseInsensitive, range: NSRange(location: start, length: end - start))
            guard range.location != NSNotFound, range.length > 0 else { break }
            found.append(range)
            start = NSMaxRange(range)
        }
        return found
    }
}
