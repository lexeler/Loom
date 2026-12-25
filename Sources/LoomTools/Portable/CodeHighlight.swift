import Foundation
import LoomCompiler

public struct LoomCodeDiagnostic: Equatable {
    public let line: Int
    public let column: Int
    public let message: String
    public let isError: Bool

    public init(line: Int, column: Int, message: String, isError: Bool = true) {
        self.line = line
        self.column = column
        self.message = message
        self.isError = isError
    }
}

public struct LoomCodeToken: Equatable {
    public enum Kind: String {
        case keyword, view, string, number, comment, symbol, enumCase, binding, interpolation
        case library, member, state, key, literal
    }

    public let kind: Kind
    public let range: NSRange
}

extension LoomCodeToken {
    static func classify(_ text: String, syntax: CodeTyping.Syntax, libraries: Set<String>) -> [LoomCodeToken] {
        CodeTokenPages(text, syntax: syntax, libraries: libraries).tokens()
    }

    static func json(_ text: String) -> [LoomCodeToken] {
        let chars = Array(text.utf16)
        var out: [LoomCodeToken] = []
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == 34 {
                var j = i + 1
                while j < chars.count, chars[j] != 34, chars[j] != 10 {
                    j += chars[j] == 92 ? 2 : 1
                }
                let end = j < chars.count && chars[j] == 34 ? j + 1 : min(j, chars.count)
                var k = end
                while k < chars.count, chars[k] == 32 || chars[k] == 9 { k += 1 }
                let isKey = k < chars.count && chars[k] == 58
                out.append(LoomCodeToken(kind: isKey ? .key : .string, range: NSRange(location: i, length: end - i)))
                i = end
            } else if c == 45 || (48...57).contains(c) {
                var j = i + 1
                while j < chars.count, (48...57).contains(chars[j]) || chars[j] == 46 || chars[j] == 101 || chars[j] == 69 || chars[j] == 43 || chars[j] == 45 { j += 1 }
                out.append(LoomCodeToken(kind: .number, range: NSRange(location: i, length: j - i)))
                i = j
            } else if (97...122).contains(c) {
                var j = i
                while j < chars.count, (97...122).contains(chars[j]) { j += 1 }
                let word = String(decoding: chars[i..<j], as: UTF16.self)
                if ["true", "false", "null"].contains(word) { out.append(LoomCodeToken(kind: .literal, range: NSRange(location: i, length: j - i))) }
                i = j
            } else {
                i += 1
            }
        }
        return out
    }
}

struct CodeTokenPages {
    struct Change {
        let range: NSRange
        let tokens: [LoomCodeToken]
        let replaced: [LoomCodeToken]?
    }

    private struct Page {
        var start: Int
        var tokens: [LoomCodeToken]
        var names: Set<String> = []
        var states: [String] = []

        var placed: [LoomCodeToken] { tokens.map { $0.moved(by: start) } }
    }

    private struct Scan {
        let start: Int
        let text: NSString
        var tokens: [LoomToken] = []
    }

    static let pageLength = 256
    private static let state = try? NSRegularExpression(pattern: "\\bstate\\s+([A-Za-z_][A-Za-z0-9_]*)")

    let syntax: CodeTyping.Syntax
    let libraries: Set<String>
    private(set) var length = 0
    private var pages: [Page] = []
    private var states: [String: Int] = [:]

    init(_ text: String = "", syntax: CodeTyping.Syntax = .plain, libraries: Set<String> = []) {
        (self.syntax, self.libraries) = (syntax, libraries)
        replace(NSRange(), with: text.utf16.count, in: text)
    }

    func tokens() -> [LoomCodeToken] { pages.flatMap(\.placed) }

    func tokens(in range: Range<Int>) -> [LoomCodeToken] {
        var found: [LoomCodeToken] = []
        for page in pages[pageIndex(at: range.lowerBound)...] {
            guard page.start < range.upperBound else { break }
            for token in page.tokens[page.tokens.firstPosition { NSMaxRange($0.range) + page.start > range.lowerBound }...] {
                guard token.range.location + page.start < range.upperBound else { break }
                found.append(token.moved(by: page.start))
            }
        }
        return found
    }

    func kind(at offset: Int) -> LoomCodeToken.Kind? {
        guard offset >= 0, offset < length, !pages.isEmpty else { return nil }
        let page = pages[pageIndex(at: offset)], index = page.tokens.firstPosition { NSMaxRange($0.range) + page.start > offset }
        return index < page.tokens.count && page.tokens[index].range.location + page.start <= offset ? page.tokens[index].kind : nil
    }

    @discardableResult
    mutating func replace(_ old: NSRange, with inserted: Int, in source: String) -> Change {
        let delta = inserted - old.length, text = source as NSString
        length += delta
        guard syntax != .plain else { return Change(range: NSRange(location: old.location, length: inserted), tokens: [], replaced: []) }
        let first = pageIndex(at: old.location), start = pages.isEmpty ? 0 : pages[first].start
        var last = min(first + 1, pages.count), step = 1
        while last < pages.count, pages[last].start < NSMaxRange(old) { last += 1 }
        var end = 0, scans: [Scan] = []
        while true {
            end = last < pages.count ? pages[last].start + delta : length
            let (found, isClosed) = scan(text.substring(with: NSRange(location: start, length: end - start)), at: start)
            scans = found
            if last == pages.count || isClosed { break }
            (last, step) = (min(pages.count, last + step), step * 4)
        }
        let names = scans.map { Self.states(in: $0.text, syntax: syntax) }
        let changed = count(names.joined(), replacing: pages[first..<last].lazy.map(\.states).joined())
        let replaced = pages[first..<last].flatMap(\.placed)
        let added = zip(scans, names).map { page($0, states: $1) }, own = first..<first + added.count
        pages.replaceSubrange(first..<last, with: added)
        if delta != 0 { for index in own.upperBound..<pages.count { pages[index].start += delta } }
        guard !changed.isEmpty else {
            return Change(range: NSRange(location: start, length: end - start), tokens: pages[own].flatMap(\.placed), replaced: replaced)
        }
        var (low, high) = (own.lowerBound, own.upperBound)
        for index in pages.indices where !own.contains(index) && changed.contains(where: pages[index].names.contains) {
            let start = pages[index].start, part = text.substring(with: NSRange(location: start, length: self.end(of: index) - start))
            pages[index] = page(Scan(start: start, text: part as NSString, tokens: LoomSyntax.tokens(part)), states: pages[index].states)
            (low, high) = (min(low, index), max(high, index + 1))
        }
        return Change(range: NSRange(location: pages[low].start, length: self.end(of: high - 1) - pages[low].start), tokens: pages[low..<high].flatMap(\.placed), replaced: nil)
    }

    private func pageIndex(at offset: Int) -> Int { max(0, pages.firstPosition { $0.start > offset } - 1) }

    private func end(of page: Int) -> Int { page + 1 < pages.count ? pages[page + 1].start : length }

    private mutating func count(_ added: some Sequence<String>, replacing removed: some Sequence<String>) -> Set<String> {
        var changes: [String: Int] = [:]
        for name in added { changes[name, default: 0] += 1 }
        for name in removed { changes[name, default: 0] -= 1 }
        var changed: Set<String> = []
        for (name, change) in changes where change != 0 {
            let before = states[name] ?? 0, after = before + change
            states[name] = after > 0 ? after : nil
            if (before > 0) != (after > 0) { changed.insert(name) }
        }
        return changed
    }

    private func scan(_ text: String, at start: Int) -> (scans: [Scan], isClosed: Bool) {
        syntax == .json ? Self.scanJSON(text, at: start) : Self.scanLoom(text, at: start)
    }

    private static func scanJSON(_ text: String, at start: Int) -> (scans: [Scan], isClosed: Bool) {
        let units = Array(text.utf16)
        func isBreak(_ index: Int) -> Bool { index >= 0 && units[index] == 10 && (index == 0 || units[index - 1] != 92) }
        var scans: [Scan] = [], from = 0
        for index in units.indices where index + 1 == units.count || index + 1 - from >= pageLength && isBreak(index) {
            scans.append(Scan(start: start + from, text: String(decoding: units[from...index], as: UTF16.self) as NSString))
            from = index + 1
        }
        return (scans.isEmpty ? [Scan(start: start, text: "")] : scans, isBreak(units.count - 1))
    }

    private static func scanLoom(_ source: String, at start: Int) -> (scans: [Scan], isClosed: Bool) {
        let text = source as NSString, (found, isClosed) = LoomSyntax.tokenPages(source)
        var pages: [LoomTokenPage] = []
        for page in found {
            if let last = pages.last, endsInState(text, before: page.start) {
                pages[pages.count - 1] = last.joined(with: page)
            } else {
                pages.append(page)
            }
        }
        let scans = pages.enumerated().map { index, page in
            let end = index + 1 < pages.count ? pages[index + 1].start : text.length
            return Scan(start: start + page.start, text: text.substring(with: NSRange(location: page.start, length: end - page.start)) as NSString, tokens: page.tokens)
        }
        return (scans, isClosed && text.length > 0 && text.character(at: text.length - 1) == 10 && !endsInState(text, before: text.length))
    }

    private static func endsInState(_ text: NSString, before offset: Int) -> Bool {
        var end = offset
        while end > 0, isSpace(text.character(at: end - 1)) { end -= 1 }
        return end >= 5 && text.substring(with: NSRange(location: end - 5, length: 5)) == "state"
    }

    private static func isSpace(_ unit: UInt16) -> Bool {
        switch unit {
        case 0...32, 0x85, 0xA0, 0x1680, 0x180E, 0x2000...0x200F, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: return true
        default: return false
        }
    }

    private static func states(in text: NSString, syntax: CodeTyping.Syntax) -> [String] {
        guard syntax == .loom, let state else { return [] }
        return state.matches(in: text as String, range: NSRange(location: 0, length: text.length)).map { text.substring(with: $0.range(at: 1)) }
    }

    private func page(_ scan: Scan, states own: [String]) -> Page {
        let text = scan.text
        guard syntax == .loom else { return Page(start: scan.start, tokens: LoomCodeToken.json(text as String)) }
        var page = Page(start: scan.start, tokens: [], states: own)
        page.tokens.reserveCapacity(scan.tokens.count)
        for token in scan.tokens {
            let kind: LoomCodeToken.Kind
            switch token.kind {
            case .keyword: kind = .keyword
            case .view: kind = .view
            case .string: kind = .string
            case .interpolation: kind = .interpolation
            case .number: kind = .number
            case .comment: kind = .comment
            case .symbol: kind = .symbol
            case .enumCase:
                let end = NSMaxRange(token.range)
                let next = end < text.length ? text.character(at: end) : 0
                let beforeDot = token.range.location > 1 ? text.character(at: token.range.location - 2) : 0
                let chained = (beforeDot >= 48 && beforeDot <= 57) || (beforeDot >= 65 && beforeDot <= 90) || (beforeDot >= 97 && beforeDot <= 122) || beforeDot == 95 || beforeDot == 41 || beforeDot == 34
                kind = next == 40 || chained ? .member : .enumCase
            case .binding: kind = .binding
            case .identifier:
                let name = text.substring(with: token.range)
                let end = NSMaxRange(token.range)
                let next = end < text.length ? text.character(at: end) : 0
                let previous = token.range.location > 0 ? text.character(at: token.range.location - 1) : 0
                if next == 46, libraries.contains(name) {
                    kind = .library
                } else if previous == 46 {
                    kind = .member
                } else {
                    page.names.insert(name)
                    guard states[name] != nil else { continue }
                    kind = .state
                }
            }
            page.tokens.append(LoomCodeToken(kind: kind, range: token.range))
        }
        return page
    }
}

private extension LoomCodeToken {
    func moved(by offset: Int) -> LoomCodeToken { LoomCodeToken(kind: kind, range: NSRange(location: range.location + offset, length: range.length)) }
}

extension Array {
    func firstPosition(where matches: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if matches(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

struct CodeRepaint: Equatable {
    let range: NSRange
    let tokens: [LoomCodeToken]
}

struct CodeHighlight {
    private enum PendingJSONEdit {
        case none
        case single(range: NSRange, delta: Int)
        case multiple
    }

    private var pendingJSONEdit: PendingJSONEdit = .none
    private var jsonLinesAreIndependent = true
    private var pendingEdit: NSRange?
    private var highlighted = CodeTokenPages()

    mutating func noteEdit(_ range: NSRange, changeInLength delta: Int, syntax: CodeTyping.Syntax) {
        if let pending = pendingEdit {
            let start = min(pending.location, range.location)
            pendingEdit = NSRange(location: start, length: max(NSMaxRange(pending) + delta, NSMaxRange(range)) - start)
        } else {
            pendingEdit = range
        }
        guard syntax == .json else { return }
        if case .none = pendingJSONEdit {
            pendingJSONEdit = .single(range: range, delta: delta)
        } else {
            pendingJSONEdit = .multiple
        }
    }

    mutating func discardEdits() {
        pendingJSONEdit = .none
        pendingEdit = nil
    }

    mutating func repaintAll(_ source: String, length: Int, syntax: CodeTyping.Syntax, libraries: Set<String>) -> CodeRepaint {
        discardEdits()
        if syntax == .json { jsonLinesAreIndependent = !source.contains("\\\n") }
        guard syntax == .loom else {
            highlighted = CodeTokenPages()
            return CodeRepaint(range: NSRange(location: 0, length: length), tokens: LoomCodeToken.classify(source, syntax: syntax, libraries: libraries))
        }
        highlighted = CodeTokenPages(source, syntax: syntax, libraries: libraries)
        return CodeRepaint(range: NSRange(location: 0, length: length), tokens: highlighted.tokens())
    }

    mutating func repaintEdit(_ source: @autoclosure () -> String, length: Int, syntax: CodeTyping.Syntax, libraries: Set<String>) -> CodeRepaint? {
        guard syntax == .loom, highlighted.syntax == .loom, highlighted.libraries == libraries, let edited = pendingEdit else { return nil }
        pendingEdit = nil
        let delta = length - highlighted.length
        guard NSMaxRange(edited) <= length, edited.length >= delta else { return nil }
        let change = highlighted.replace(NSRange(location: edited.location, length: edited.length - delta), with: edited.length, in: source())
        let new = change.tokens
        var low = change.range.location, high = NSMaxRange(change.range), kept = new[...]
        if let old = change.replaced {
            var prefix = 0
            while prefix < old.count && prefix < new.count && old[prefix] == new[prefix] && NSMaxRange(new[prefix].range) <= edited.location { prefix += 1 }
            var suffix = 0
            while suffix < old.count - prefix && suffix < new.count - prefix {
                let a = old[old.count - 1 - suffix], b = new[new.count - 1 - suffix]
                guard a.kind == b.kind, a.range.length == b.range.length, a.range.location + delta == b.range.location,
                      b.range.location >= NSMaxRange(edited) else { break }
                suffix += 1
            }
            kept = new[prefix..<(new.count - suffix)]
            low = min(edited.location, prefix > 0 ? NSMaxRange(new[prefix - 1].range) : low)
            high = max(NSMaxRange(edited), suffix > 0 ? new[new.count - suffix].range.location : high)
        }
        return CodeRepaint(range: NSRange(location: low, length: high - low), tokens: kept.map { $0.moved(by: -low) })
    }

    mutating func repaintJSONEdit(_ source: @autoclosure () -> String, length: Int, syntax: CodeTyping.Syntax, lines: inout LineOffsetIndex) -> CodeRepaint? {
        guard syntax == .json, jsonLinesAreIndependent, case let .single(edited, delta) = pendingJSONEdit else { return nil }
        let oldLength = lines.totalLength
        guard length == oldLength + delta, edited.location <= oldLength,
              edited.length >= delta, NSMaxRange(edited) <= length else { return nil }
        let oldRange = NSRange(location: edited.location, length: edited.length - delta)
        let line = lines.line(forOffset: edited.location)
        let start = lines.offset(forLine: line)
        let end = line < lines.lineCount ? lines.offset(forLine: line + 1) : oldLength
        guard NSMaxRange(oldRange) <= end, line == lines.lineCount || NSMaxRange(oldRange) < end else { return nil }
        let text = source() as NSString
        let replacement = text.substring(with: edited)
        let range = NSRange(location: start, length: end + delta - start)
        let changedLine = text.substring(with: range)
        guard !changedLine.contains("\\\n"),
              lines.applyEdit(range: oldRange, replacement: replacement, newLength: length) else { return nil }
        pendingJSONEdit = .none
        return CodeRepaint(range: range, tokens: LoomCodeToken.json(changedLine))
    }
}
