public struct LoomTextEdit: Equatable, Sendable {
    private struct Snapshot: Equatable {
        let text: String
        let anchor: Int
        let caret: Int
    }

    public enum EditKind: Sendable { case typing, deleting, other }

    private struct Run: Equatable {
        let kind: EditKind
        let end: Int

        func continues(_ kind: EditKind, _ range: Range<Int>) -> Bool {
            self.kind == kind && (kind == .typing ? range == end..<end : range.lowerBound == end || range.upperBound == end)
        }
    }

    public static let undoLimit = 200

    public private(set) var text: String
    public private(set) var anchor: Int
    public private(set) var caret: Int
    public private(set) var marked: Range<Int>?
    public var limit: Int
    public var multiline: Bool
    public var allow = ""
    private var origin: Snapshot?
    private var compositionSource: Range<Int>?
    private var groupStart: Snapshot?
    private var run: Run?
    private var undo: [Snapshot] = []
    private var future: [Snapshot] = []

    public init(_ text: String = "", limit: Int = 0, multiline: Bool = false) {
        self.text = text
        self.limit = limit
        self.multiline = multiline
        caret = text.utf16.count
        anchor = caret
    }

    public var length: Int { text.utf16.count }
    public var selection: Range<Int> { min(anchor, caret)..<max(anchor, caret) }
    public var selected: String { self[selection] }
    public var isTyping: Bool { run?.kind == .typing }
    public var undoDepth: Int { min(Self.undoLimit, undo.count + (pendingUndo == nil ? 0 : 1)) }

    public subscript(range: Range<Int>) -> String {
        let range = snapped(range)
        return String(text[index(range.lowerBound)..<index(range.upperBound)])
    }

    private func index(_ offset: Int) -> String.Index {
        let at = text.utf16.index(text.startIndex, offsetBy: max(0, min(length, offset)))
        return at.samePosition(in: text.unicodeScalars) ?? text.unicodeScalars.index(before: text.unicodeScalars.index(after: at))
    }

    public func snapped(_ offset: Int) -> Int { index(offset).utf16Offset(in: text) }

    public func snapped(_ range: Range<Int>) -> Range<Int> {
        let start = snapped(range.lowerBound)
        return start..<max(start, snapped(range.upperBound))
    }

    public func bytes(before offset: Int) -> Int { text[..<index(offset)].utf8.count }

    public func offset(byte: Int) -> Int {
        let at = text.utf8.index(text.startIndex, offsetBy: max(0, min(text.utf8.count, byte)))
        return (at.samePosition(in: text.unicodeScalars) ?? text.unicodeScalars.index(before: text.unicodeScalars.index(after: at))).utf16Offset(in: text)
    }

    private func start(holding offset: Int) -> String.Index {
        let at = index(offset)
        guard at < text.endIndex else { return at }
        let held = text[..<text.unicodeScalars.index(after: at)]
        return held.index(before: held.endIndex)
    }

    public func characters(before offset: Int) -> Int { text[..<start(holding: offset)].count }

    public func offset(character: Int) -> Int { text.prefix(max(0, character)).utf16.count }
    public func character(at offset: Int) -> Int { start(holding: offset).utf16Offset(in: text) }

    public func before(_ offset: Int) -> Int {
        let offset = snapped(offset), start = character(at: offset)
        return start < offset ? start : character(at: offset - 1)
    }

    public func after(_ offset: Int) -> Int {
        let start = index(character(at: offset))
        return start < text.endIndex ? text.index(after: start).utf16Offset(in: text) : length
    }

    public func pasted(_ text: String) -> String {
        guard !multiline, let line = LoomSingleLine.joined(text), !line.isEmpty else { return text }
        return line
    }

    public static func isWord<Text: BidirectionalCollection<Character>>(_ characters: Text, _ at: Text.Index) -> Bool {
        let c = characters[at]
        if c.isLetter || c.isNumber || c == "_" { return true }
        let next = characters.index(after: at)
        guard joinsWords(c), at > characters.startIndex else { return false }
        let before = characters[characters.index(before: at)]
        if c == "'" || c == "\u{5F3}", isHebrew(before) { return true }
        guard next < characters.endIndex else { return false }
        let after = characters[next]
        switch c {
        case "\"", "\u{5F4}": return isHebrew(before) && isHebrew(after)
        case ",", ";", "\u{66B}", "\u{66C}": return before.isNumber && after.isNumber
        case "\u{AD}", "\u{B7}": return before.isLetter && after.isLetter
        default: return before.isNumber && after.isNumber || before.isLetter && after.isLetter
        }
    }

    private static func joinsWords(_ c: Character) -> Bool {
        switch c {
        case "'", "\u{2019}", ".", ",", ";", "\"", "\u{5F3}", "\u{5F4}", "\u{66B}", "\u{66C}", "\u{AD}", "\u{B7}": return true
        default: return false
        }
    }

    private static func isHebrew(_ c: Character) -> Bool {
        c.unicodeScalars.first.map { (0x5D0...0x5F2).contains($0.value) || (0xFB1D...0xFB4F).contains($0.value) } ?? false
    }

    public func word(from offset: Int, forward: Bool) -> Int {
        var at = index(character(at: offset))
        if !forward, at < index(offset) { at = text.index(after: at) }
        func skip(_ letters: Bool) {
            while forward ? at < text.endIndex : at > text.startIndex {
                let next = forward ? at : text.index(before: at)
                guard Self.isWord(text, next) == letters else { return }
                at = forward ? text.index(after: at) : next
            }
        }
        skip(false)
        skip(true)
        return at.utf16Offset(in: text)
    }

    public func word(at offset: Int) -> Range<Int> {
        func kind(_ at: String.Index) -> Int {
            let c = text[at]
            return c.isNewline ? 0 : Self.isWord(text, at) ? 1 : c.isWhitespace ? 2 : 3
        }
        var start = index(character(at: offset))
        if start > text.startIndex, start == text.endIndex || kind(start) == 0 { start = text.index(before: start) }
        let found = start < text.endIndex ? kind(start) : 0
        guard found != 0 else {
            let empty = snapped(offset)
            return empty..<empty
        }
        var end = text.index(after: start)
        while start > text.startIndex {
            let before = text.index(before: start)
            guard kind(before) == found else { break }
            start = before
        }
        while end < text.endIndex, kind(end) == found { end = text.index(after: end) }
        return start.utf16Offset(in: text)..<end.utf16Offset(in: text)
    }

    public mutating func place(_ offset: Int, extending: Bool = false) {
        run = nil
        caret = snapped(offset)
        if !extending { anchor = caret }
    }

    public mutating func select(_ range: Range<Int>, reversed: Bool = false) {
        run = nil
        let range = snapped(range)
        anchor = reversed ? range.upperBound : range.lowerBound
        caret = reversed ? range.lowerBound : range.upperBound
    }

    public mutating func reset(_ value: String) {
        guard !Self.same(value, text) else { return }
        text = value
        marked = nil
        origin = nil
        compositionSource = nil
        run = nil
        undo = []
        future = []
        caret = snapped(caret)
        anchor = snapped(anchor)
        if groupStart != nil { groupStart = snapshot }
    }

    func clean(_ insert: String) -> String {
        var made = String.UnicodeScalarView()
        var returned = false
        for scalar in insert.unicodeScalars {
            let separator = scalar == "\r" || scalar.value == 0x85 || scalar.value == 0x2028 || scalar.value == 0x2029
            let line = separator || (scalar == "\n" && !returned)
            returned = scalar == "\r"
            if line {
                if multiline { made.append("\n") }
            } else if scalar == "\t" || (scalar.value >= 0x20 && scalar.value != 0x7f) {
                made.append(scalar)
            }
        }
        return String(made)
    }

    func normalizedInput(_ raw: String) -> String? {
        let insert = clean(raw)
        return raw.isEmpty || !insert.isEmpty ? insert : nil
    }

    func fitted(_ insert: String, _ range: Range<Int>) -> String {
        guard limit > 0, !insert.isEmpty else { return insert }
        let start = index(range.lowerBound), end = index(range.upperBound)
        guard length - text.utf16.distance(from: start, to: end) + insert.utf16.count > limit else { return insert }
        let head = text[..<start], tail = text[end...]
        let kept = (String(head) + tail).count
        let available = max(0, limit - kept)
        let joinAllowance = (head.isEmpty ? 0 : 2) + (tail.isEmpty ? 0 : 2)
        var made = available >= insert.utf8.count ? insert : String(insert.prefix(available + joinAllowance))
        while !made.isEmpty, (head + made + tail).count > limit { made.removeLast() }
        return made
    }

    private mutating func splice(_ range: Range<Int>, _ insert: String) {
        text.replaceSubrange(index(range.lowerBound)..<index(range.upperBound), with: insert)
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.utf8.count == b.utf8.count && Array(a.utf8) == Array(b.utf8)
    }

    private var snapshot: Snapshot { Snapshot(text: text, anchor: anchor, caret: caret) }

    var committedText: String { origin?.text ?? text }

    private var pendingUndo: Snapshot? {
        guard let groupStart, !Self.same(groupStart.text, committedText) else { return nil }
        return groupStart
    }

    mutating func beginUndoGroup() {
        groupStart = origin ?? snapshot
    }

    mutating func endUndoGroup() {
        if let pendingUndo { recordCommit(pendingUndo) }
        groupStart = nil
    }

    private mutating func record(_ old: Snapshot, as kind: EditKind = .other, over range: Range<Int> = 0..<0) {
        guard groupStart == nil, !Self.same(old.text, text) else { return }
        if run?.continues(kind, range) != true { recordCommit(old) }
        run = kind == .other ? nil : Run(kind: kind, end: caret)
    }

    private mutating func recordCommit(_ old: Snapshot) {
        run = nil
        future.removeAll(keepingCapacity: true)
        appendUndo(old)
    }

    private mutating func appendUndo(_ old: Snapshot) {
        undo.append(old)
        if undo.count > Self.undoLimit { undo.removeFirst() }
    }

    private mutating func finish() {
        marked = nil
        if let old = origin { record(old) }
        origin = nil
        compositionSource = nil
    }

    @discardableResult
    public mutating func replace(_ range: Range<Int>? = nil, with raw: String, as kind: EditKind = .other) -> Bool {
        guard let insert = normalizedInput(raw) else { return false }
        var target = range.map(snapped) ?? marked ?? selection
        var old = snapshot
        guard LoomTextFilter.allows(allow, insert) else {
            if let origin, range == nil || target == marked { restore(origin) }
            return false
        }
        if let range, let kept = marked, !range.isEmpty || !insert.isEmpty, target.upperBound <= kept.lowerBound || target.lowerBound >= kept.upperBound {
            let made = fitted(insert, target)
            if !target.isEmpty || !made.isEmpty { compositionSource = nil }
            splice(target, made)
            let shift = made.utf16.count - target.count
            func moved(_ offset: Int) -> Int { offset >= target.upperBound ? offset + shift : min(offset, target.lowerBound) }
            if target.upperBound <= kept.lowerBound { marked = kept.lowerBound + shift..<kept.upperBound + shift }
            anchor = snapped(moved(anchor))
            caret = snapped(moved(caret))
            return true
        }
        if let kept = marked, target != kept {
            target = snapped(unmark(moving: target))
            old = snapshot
        }
        let made = fitted(insert, target)
        guard marked != nil || !made.isEmpty || insert.isEmpty else { return true }
        let far = made.isEmpty && range != nil && !target.contains(caret)
        let shift = caret >= target.upperBound ? target.count : 0
        splice(target, made)
        caret = snapped(far ? caret - shift : target.lowerBound + made.utf16.count)
        anchor = caret
        if marked != nil { finish() } else { record(old, as: kind, over: target) }
        return true
    }

    @discardableResult
    public mutating func drop(_ text: String, at offset: Int, moving source: Range<Int>? = nil) -> Bool {
        guard marked == nil else { return false }
        var made = self, place = character(at: offset)
        if groupStart == nil { made.beginUndoGroup() }
        if let source = source.map(snapped) {
            made.replace(source, with: "")
            if place >= source.upperBound { place -= source.count }
        }
        let rest = made.length
        made.replace(place..<place, with: made.pasted(text))
        let added = made.length - rest
        guard added > 0, source == nil || made.length == length else { return false }
        made.select(place..<place + added)
        if groupStart == nil { made.endUndoGroup() }
        self = made
        return true
    }

    public mutating func mark(_ range: Range<Int>? = nil, with raw: String, selected: Range<Int>? = nil) {
        guard let insert = normalizedInput(raw) else { return }
        guard marked != nil || !insert.isEmpty else { return }
        let target = range.map(snapped) ?? marked ?? selection
        if origin == nil {
            origin = snapshot
            compositionSource = target
        } else if target != marked {
            compositionSource = nil
        }
        splice(target, insert)
        let start = target.lowerBound, end = start + insert.utf16.count
        marked = start..<end
        if let selected {
            let from = snapped(min(end, start + max(0, selected.lowerBound)))
            anchor = max(start, from)
            caret = max(anchor, snapped(min(end, start + max(0, selected.upperBound))))
        } else {
            anchor = end
            caret = end
        }
        if insert.isEmpty { finish() }
    }

    public mutating func compose(_ range: Range<Int>) {
        var range = snapped(range)
        guard !range.isEmpty else { return unmark() }
        let keepsDraft = marked?.clamped(to: range) == marked
        if !keepsDraft, let draft = marked, let old = rejectedDraftOrigin {
            let restored = compositionSource.flatMap { restoredRegion(range, outside: draft, replacing: $0, in: old.text) }
            restore(old)
            guard let restored else { return }
            range = restored
        }
        let excess = keepsDraft ? nil : markedExcess
        if origin == nil {
            origin = snapshot
            compositionSource = range
        } else if keepsDraft, let draft = marked, let source = compositionSource {
            let before = draft.lowerBound - range.lowerBound
            let after = range.upperBound - draft.upperBound
            compositionSource = (source.lowerBound - before)..<(source.upperBound + after)
        } else {
            compositionSource = nil
        }
        marked = range
        if let excess { erase(excess) }
        if marked?.isEmpty == true { finish() }
    }

    private var rejectedDraftOrigin: Snapshot? {
        guard !allow.isEmpty, let draft = marked, let origin, !Self.same(origin.text, text),
              !LoomTextFilter.allows(allow, self[draft]) else { return nil }
        return origin
    }

    private func restoredRegion(_ range: Range<Int>, outside draft: Range<Int>, replacing source: Range<Int>, in previousText: String) -> Range<Int>? {
        guard source.lowerBound == draft.lowerBound else { return nil }
        let shift: Int
        if range.upperBound <= draft.lowerBound {
            shift = 0
        } else if range.lowerBound >= draft.upperBound {
            shift = source.upperBound - draft.upperBound
        } else {
            return nil
        }
        let previous = previousText.utf16
        let start = range.lowerBound + shift, end = range.upperBound + shift
        let lower = previous.index(previous.startIndex, offsetBy: start)
        let upper = previous.index(lower, offsetBy: end - start)
        guard lower.samePosition(in: previousText) != nil, upper.samePosition(in: previousText) != nil else { return nil }
        return start..<end
    }

    public mutating func unmark() { _ = unmark(moving: selection) }

    mutating func unmark(moving range: Range<Int>) -> Range<Int> {
        guard marked != nil else { return range }
        if let old = rejectedDraftOrigin {
            restore(old)
            return selection
        }
        let excess = markedExcess
        if let excess { erase(excess) }
        finish()
        return excess.map { Self.moved(range, erasing: $0) } ?? range
    }

    private var markedExcess: Range<Int>? {
        guard let marked else { return nil }
        let end = marked.lowerBound + fitted(self[marked], marked).utf16.count
        return end < marked.upperBound ? end..<marked.upperBound : nil
    }

    public mutating func cancel() {
        guard marked != nil else { return }
        mark(with: "")
    }

    public mutating func delete(_ ranges: [Range<Int>]) {
        let old = snapshot
        var merged: [Range<Int>] = []
        for range in ranges.map(snapped).sorted(by: { $0.lowerBound < $1.lowerBound }) where !range.isEmpty {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        if let marked, merged.contains(where: { $0.lowerBound < marked.lowerBound || $0.upperBound > marked.upperBound }) {
            compositionSource = nil
        }
        for range in merged.reversed() { erase(range) }
        if origin == nil { record(old) } else if marked?.isEmpty != false { finish() }
    }

    private mutating func erase(_ range: Range<Int>) {
        splice(range, "")
        anchor = snapped(Self.moved(anchor, erasing: range))
        caret = snapped(Self.moved(caret, erasing: range))
        marked = marked.map { Self.moved($0, erasing: range) }
    }

    private static func moved(_ offset: Int, erasing range: Range<Int>) -> Int {
        offset >= range.upperBound ? offset - range.count : min(offset, range.lowerBound)
    }

    private static func moved(_ span: Range<Int>, erasing range: Range<Int>) -> Range<Int> {
        moved(span.lowerBound, erasing: range)..<moved(span.upperBound, erasing: range)
    }

    public var revertible: Bool { origin != nil || !undo.isEmpty || pendingUndo != nil }

    public var canRedo: Bool { origin == nil && !future.isEmpty && pendingUndo == nil }

    public mutating func revert() {
        if let origin {
            restore(origin)
            return
        }
        let old: Snapshot
        if let pendingUndo {
            old = pendingUndo
            future.removeAll(keepingCapacity: true)
            if undo.count == Self.undoLimit { undo.removeFirst() }
        } else if let last = undo.popLast() {
            old = last
        } else {
            return
        }
        future.append(snapshot)
        restore(old)
        if groupStart != nil { groupStart = old }
    }

    public mutating func redo() {
        guard canRedo, let next = future.popLast() else { return }
        appendUndo(snapshot)
        restore(next)
        if groupStart != nil { groupStart = next }
    }

    private mutating func restore(_ old: Snapshot) {
        run = nil
        text = old.text
        anchor = old.anchor
        caret = old.caret
        marked = nil
        origin = nil
        compositionSource = nil
    }
}
