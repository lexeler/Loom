import Foundation

struct CodeBuffer {
    enum Move {
        case left, right, wordLeft, wordRight, lineStart, lineEnd, start, end
    }

    private struct Step {
        let location: Int
        let removed: String
        var inserted: String
        let before: NSRange
        var after: NSRange
        var isTyped: Bool

        var written: NSRange { NSRange(location: location, length: inserted.utf16.count) }
    }

    static let undoLimit = 1000

    var syntax: CodeTyping.Syntax = .loom
    private(set) var text = ""
    private(set) var selection = NSRange(location: 0, length: 0)
    private(set) var lines = LineOffsetIndex()
    private var anchor = 0
    private var done: [Step] = []
    private var undone: [Step] = []

    private var source: NSString { text as NSString }
    private var typing: CodeTyping { CodeTyping(text, syntax: syntax) }
    var length: Int { lines.totalLength }
    var head: Int { selection.location == anchor ? NSMaxRange(selection) : selection.location }
    var canUndo: Bool { !done.isEmpty }
    var canRedo: Bool { !undone.isEmpty }
    var selectedText: String { source.substring(with: selection) }

    init(_ text: String = "", syntax: CodeTyping.Syntax = .loom) {
        self.syntax = syntax
        reset(text)
    }

    mutating func reset(_ text: String) {
        self.text = text
        lines.rebuild(text)
        (done, undone) = ([], [])
        select(NSRange(location: 0, length: 0))
    }

    mutating func select(_ range: NSRange) {
        let start = boundary(range.location, forward: false), end = boundary(range.location + max(0, range.length), forward: true)
        selection = NSRange(location: start, length: max(0, end - start))
        anchor = start
        endTyping()
    }

    mutating func moveHead(to offset: Int, extending: Bool) {
        let head = boundary(offset, forward: false), start = extending ? anchor : head
        anchor = start
        selection = NSRange(location: min(start, head), length: abs(head - start))
        endTyping()
    }

    mutating func move(_ move: Move, extending: Bool) {
        if !extending, selection.length > 0, move == .left || move == .right {
            return moveHead(to: move == .left ? selection.location : NSMaxRange(selection), extending: false)
        }
        moveHead(to: destination(move), extending: extending)
    }

    func destination(_ move: Move) -> Int {
        switch move {
        case .left: return step(from: head, forward: false)
        case .right: return step(from: head, forward: true)
        case .wordLeft: return word(from: head, forward: false)
        case .wordRight: return word(from: head, forward: true)
        case .lineStart: return lineStart(at: head)
        case .lineEnd: return content(ofLineAt: head).upperBound
        case .start: return 0
        case .end: return length
        }
    }

    func content(ofLineAt offset: Int) -> Range<Int> {
        let line = lines.line(forOffset: offset), start = lines.offset(forLine: line)
        guard line < lines.lineCount else { return start..<length }
        let end = lines.offset(forLine: line + 1) - 1
        return start..<(end > start && source.character(at: end - 1) == 13 ? end - 1 : end)
    }

    func unit(clicks: Int, at offset: Int) -> NSRange {
        if clicks >= 3 {
            let line = lines.line(forOffset: offset), start = lines.offset(forLine: line)
            return NSRange(location: start, length: (line < lines.lineCount ? lines.offset(forLine: line + 1) : length) - start)
        }
        guard clicks == 2, length > 0 else { return NSRange(location: offset, length: 0) }
        let text = source, at = min(offset, length - 1)
        guard isWord(text.character(at: at)) else { return text.rangeOfComposedCharacterSequence(at: at) }
        var start = at, end = at + 1
        while start > 0, isWord(text.character(at: start - 1)) { start -= 1 }
        while end < length, isWord(text.character(at: end)) { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    mutating func type(_ typed: String) {
        guard typed.count == 1, let character = typed.first, selection.length == 0 else { return replace(selection, with: typed, typed: true) }
        if character.isNewline { return newline() }
        let edit = typing.insertion(of: character, at: selection.location)
        apply(edit, typed: edit.range == nil && edit.selection == nil)
    }

    mutating func newline() {
        let edit = typing.newline(at: selection.location)
        apply(CodeEdit(text: edit.text, range: selection, selection: edit.selection))
    }

    mutating func indent() { insert(String(repeating: " ", count: CodeTyping.indentWidth)) }

    mutating func insert(_ text: String, replacing range: NSRange? = nil) { replace(range ?? selection, with: text) }

    mutating func toggleComment() { apply(typing.commentToggle(selection)) }

    mutating func insertSnippet(_ snippet: String, replacing range: NSRange? = nil) {
        let range = range ?? selection
        let caret = CodeTyping.caret(inInserted: snippet).map { NSRange(location: range.location + $0, length: 0) }
        replace(range, with: snippet, selection: caret)
    }

    mutating func importLibrary(_ library: String) { apply(typing.libraryImport(library, preserving: selection)) }

    mutating func delete(_ move: Move) {
        if selection.length > 0 { return replace(selection, with: "") }
        if move == .left, let pair = typing.emptyPair(around: head) { return replace(pair, with: "") }
        let place = destination(move), target = boundary(place, forward: place > head)
        guard target != head else { return }
        replace(NSRange(location: min(head, target), length: abs(head - target)), with: "")
    }

    mutating func undo() {
        guard let step = done.popLast() else { return }
        write(step.removed, over: step.written)
        select(step.before)
        undone.append(step)
    }

    mutating func redo() {
        guard let step = undone.popLast() else { return }
        write(step.inserted, over: NSRange(location: step.location, length: step.removed.utf16.count))
        select(step.after)
        done.append(step)
    }

    func matchingBrackets(ignoring isIgnored: (Int) -> Bool) -> (Int, Int)? {
        selection.length == 0 ? typing.matchingBrackets(at: head, ignoring: isIgnored) : nil
    }

    private mutating func apply(_ edit: CodeEdit, typed: Bool = false) {
        if let text = edit.text {
            replace(edit.range ?? selection, with: text, selection: edit.selection, typed: typed)
        } else if let selection = edit.selection {
            select(selection)
        }
    }

    private mutating func replace(_ range: NSRange, with inserted: String, selection next: NSRange? = nil, typed: Bool = false) {
        let start = min(max(0, range.location), length)
        let range = NSRange(location: start, length: min(max(0, range.length), length - start))
        guard range.length > 0 || !inserted.isEmpty else { return next.map { select($0) } ?? () }
        let removed = source.substring(with: range), before = selection
        write(inserted, over: range)
        let after = next ?? NSRange(location: start + inserted.utf16.count, length: 0)
        if typed, removed.isEmpty, let last = done.last, last.isTyped, NSMaxRange(last.written) == start {
            done[done.count - 1].inserted += inserted
            done[done.count - 1].after = after
            (selection, anchor) = (after, after.location)
        } else {
            select(after)
            done.append(Step(location: start, removed: removed, inserted: inserted, before: before, after: selection, isTyped: typed))
            if done.count > Self.undoLimit { done.removeFirst() }
        }
        undone = []
    }

    private mutating func write(_ inserted: String, over range: NSRange) {
        text = source.replacingExactly(in: range, with: inserted)
        lines.rebuild(text)
    }

    private mutating func endTyping() {
        if !done.isEmpty { done[done.count - 1].isTyped = false }
    }

    private func lineStart(at offset: Int) -> Int {
        let line = content(ofLineAt: offset), text = source
        let indent = line.first { ![32, 9].contains(text.character(at: $0)) } ?? line.upperBound
        return offset == indent ? line.lowerBound : indent
    }

    private func boundary(_ offset: Int, forward: Bool) -> Int {
        guard offset > 0 else { return 0 }
        guard offset < length else { return length }
        let character = self.character(at: offset)
        return character.location == offset ? offset : forward ? NSMaxRange(character) : character.location
    }

    private func character(at offset: Int) -> NSRange {
        let text = source, unit = text.character(at: offset)
        if unit == 13, offset + 1 < length, text.character(at: offset + 1) == 10 { return NSRange(location: offset, length: 2) }
        if unit == 10, offset > 0, text.character(at: offset - 1) == 13 { return NSRange(location: offset - 1, length: 2) }
        return text.rangeOfComposedCharacterSequence(at: offset)
    }

    private func step(from offset: Int, forward: Bool) -> Int {
        if forward { return offset < length ? NSMaxRange(character(at: offset)) : length }
        return offset > 0 ? character(at: offset - 1).location : 0
    }

    private func word(from offset: Int, forward: Bool) -> Int {
        let text = source
        var at = offset
        if forward {
            while at < length, !isWord(text.character(at: at)) { at += 1 }
            while at < length, isWord(text.character(at: at)) { at += 1 }
        } else {
            while at > 0, !isWord(text.character(at: at - 1)) { at -= 1 }
            while at > 0, isWord(text.character(at: at - 1)) { at -= 1 }
        }
        return at
    }

    private func isWord(_ unit: UInt16) -> Bool {
        guard unit != 95 else { return true }
        guard let scalar = Unicode.Scalar(unit) else { return true }
        return scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }
}
