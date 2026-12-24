#if os(Linux) || os(Windows)
import CLoomHost
import Foundation
import LoomCore
import LoomSpelling
import LoomUI

struct FieldSpelling {
    static let mostLetters = 512
    static let longestTurn: UInt64 = 4_000_000

    private(set) var marks: [Range<Int>] = []
    private(set) var text = ""
    private var letters: [UInt16] = []
    private var session = LoomTextCheckingSession()
    private var pending: Range<Int>?
    private var selection = 0..<0
    private var revision: Int?
    private var isComposing = false

    var isPending: Bool { pending != nil }

    func needsUpdate(_ checker: LoomSpellingChecker) -> Bool { isPending || revision != checker.revision }

    mutating func update(_ edit: LoomTextEdit, _ checker: LoomSpellingChecker, isLeft: Bool = false) {
        follow(edit.text)
        guard edit.marked == nil else {
            isComposing = true
            return
        }
        let types = (edit.isTyping || isComposing) && !isLeft && edit.selection.isEmpty
        isComposing = false
        if revision != checker.revision {
            revision = checker.revision
            session.skippedRange = nil
            pending = letters.isEmpty ? nil : letters.indices
        } else if isLeft || selection != edit.selection {
            let caret = NSRange(isLeft ? letters.count + 1..<letters.count + 1 : edit.selection)
            if let skipped = session.takeRecheckSkippedRange(selection: caret).flatMap({ Range($0) }) { add(skipped) }
        }
        selection = edit.selection
        check(typingAt: types ? edit.caret : nil, checker)
    }

    func mark(at offset: Int) -> Range<Int>? { marks.first { $0.lowerBound <= offset && offset <= $0.upperBound } }

    private mutating func add(_ range: Range<Int>) { pending = pending.map { min($0.lowerBound, range.lowerBound)..<max($0.upperBound, range.upperBound) } ?? range }

    private mutating func follow(_ new: String) {
        guard text != new || text.utf16.count != new.utf16.count else { return }
        let old = letters
        (text, letters) = (new, Array(new.utf16))
        var start = 0, end = 0
        let shared = min(old.count, letters.count)
        while start < shared, old[start] == letters[start] { start += 1 }
        while end < shared - start, old[old.count - 1 - end] == letters[letters.count - 1 - end] { end += 1 }
        let last = old.count - end, delta = letters.count - old.count
        func untouched(_ range: Range<Int>) -> Range<Int>? {
            range.upperBound < start ? range : range.lowerBound > last ? range.lowerBound + delta..<range.upperBound + delta : nil
        }
        marks = marks.compactMap(untouched)
        pending = pending.map { min($0.lowerBound, start)..<max($0.upperBound, last) + delta }
        add(start..<letters.count - end)
        if let skipped = session.skippedRange.flatMap({ Range($0) }) {
            session.skippedRange = nil
            if let kept = untouched(skipped) { add(kept) }
        }
    }

    private mutating func check(typingAt caret: Int?, _ checker: LoomSpellingChecker) {
        guard let wanted = pending else { return }
        pending = nil
        var range = LoomSpellingWord.surroundings(of: wanted, in: letters)
        if range.count > Self.mostLetters {
            let cut = LoomSpellingWord.surroundings(of: range.lowerBound + Self.mostLetters..<range.lowerBound + Self.mostLetters, in: letters).upperBound
            if cut < range.upperBound { pending = cut..<range.upperBound }
            range = range.lowerBound..<cut
        }
        let words = LoomSpellingWord.words(in: letters, range)
        let typed = caret.flatMap { caret in words.first { $0.range.lowerBound <= caret && caret <= $0.range.upperBound } }
        var found: [Range<Int>] = []
        let start = DispatchTime.now().uptimeNanoseconds
        for word in words where word != typed {
            found += checker.misspellings(among: [word])
            guard DispatchTime.now().uptimeNanoseconds - start > Self.longestTurn, word.range.upperBound < range.upperBound else { continue }
            pending = word.range.upperBound..<(pending?.upperBound ?? range.upperBound)
            range = range.lowerBound..<word.range.upperBound
            break
        }
        let flags = session.classifyResults(found.map { .spelling(NSRange($0)) }, activeCaret: nil, textLength: letters.count).compactMap { Range($0.range) }
        if let typed { session.skippedRange = NSRange(typed.range) }
        marks = (marks.filter { !$0.overlaps(range) } + flags).sorted { $0.lowerBound < $1.lowerBound }
    }
}

extension Field {
    static func checksSpelling(_ e: Element) -> Bool { multiline(e) && !secret(e) }
}

extension FieldLayout {
    private var visible: Range<Int> {
        let row = block.height, above = Double(area.minY) - row * 2, below = Double(area.maxY) + row * 2
        let first = above < top ? 0 : spot(CGPoint(x: Double(area.minX), y: above)).offset
        return first..<max(first, below >= top + row * Double(block.lines) ? .max : spot(CGPoint(x: Double(area.minX), y: below)).offset)
    }

    func dots(under marks: [Range<Int>]) -> [CGRect] {
        let visible = visible
        return marks.filter { $0.overlaps(visible) }.flatMap(rects).filter { $0.maxY > area.minY && $0.minY < area.maxY }.flatMap { line in
            LoomTextCheckingSession.underlineDotRects(lineMinY: Double(line.minY), lineMaxY: Double(line.maxY), baselineOffsetY: block.ascent, boundsMinX: Double(line.minX),
                                                      boundsMaxX: Double(line.maxX), insetX: 0, originY: 0).map { CGRect(x: $0.origin.x, y: $0.origin.y, width: $0.size.width, height: $0.size.height) }
        }
    }
}

extension Painter {
    static let misspelled = (light: Ink(rgb: 0xFF3B30), dark: Ink(rgb: 0xFF453A))

    func spelling(_ active: Field?, _ e: Element, _ layout: FieldLayout, _ c: Canvas) {
        guard let speller = Screen.speller, Field.checksSpelling(e) else { return }
        let last = leftFields.first { $0.element === e && $0.spelling.text == (active?.edit.text ?? texts.text(e)) }
        guard let field = active ?? last else { return }
        if let active {
            if let last {
                active.spelling = last.spelling
                leftFields.removeAll { $0 === last }
            }
            active.spelling.update(active.edit, speller)
        } else if field.spelling.needsUpdate(speller) {
            field.spelling.update(field.edit, speller, isLeft: true)
        }
        if field.spelling.isPending, field.edit.marked == nil { again(1.0 / 60) }
        let marks = field.spelling.marks
        guard !marks.isEmpty else { return }
        let ink = palette.isDark ? Self.misspelled.dark : Self.misspelled.light
        for dot in layout.dots(under: marks) { c.fill(dot, Radii(Double(dot.width) / 2), ink) }
    }

    func leave(_ field: Field) {
        guard let speller = Screen.speller, let e = field.element, Field.checksSpelling(e) else { return }
        field.spelling.update(field.edit, speller, isLeft: true)
        leftFields.removeAll { $0.element == nil || $0.element === e }
        leftFields.append(field)
    }
}

extension Screen {
    func spellingMenu(_ field: Field, over offset: Int, at p: CGPoint, enabled: Set<EditMenu.Command>) -> EditMenu? {
        guard let speller = Self.speller, let e = field.element, Field.checksSpelling(e) else { return nil }
        field.spelling.update(field.edit, speller)
        guard let range = field.spelling.mark(at: offset) else { return nil }
        let word = field.edit[range], room = Int((Double(size.height) - EditMenu.spellingHeight) / EditMenu.row)
        let waiting = EditMenu(at: p, commands: EditMenu.Misspelling(range: range, word: word, guesses: []).commands + EditMenu.Command.editing, enabled: [], in: size)
        var made: EditMenu?
        speller.suggestions(for: word, limit: min(TextEditorMenuPolicy.maxSpellingGuesses, max(1, room)), isWanted: { [weak panel = waiting.panel] in panel != nil }) { [weak self, weak panel = waiting.panel] guesses in
            guard let self else { return }
            let menu = self.menu(for: EditMenu.Misspelling(range: range, word: word, guesses: guesses), at: p, enabled: enabled)
            made = menu
            guard let panel, self.painter.menu?.panel === panel else { return }
            self.painter.menu = menu
            Desktop.window(of: self.top).perform { loom_host_redraw() }
        }
        return made ?? waiting
    }

    private func menu(for misspelling: EditMenu.Misspelling, at p: CGPoint, enabled: Set<EditMenu.Command>) -> EditMenu {
        let face = type.palette.face(.init()), widest = misspelling.commands.map { Double(type.line($0.title, face, .clear).size.width) }.max() ?? 0
        return EditMenu(at: p, commands: misspelling.commands + EditMenu.Command.editing, enabled: enabled.union(misspelling.commands).subtracting([.noGuesses]),
                        width: min(EditMenu.widest, max(EditMenu.width, widest.rounded(.up) + EditMenu.inset * 2 + 20)), misspelling: misspelling, in: size)
    }

    func choose(_ command: EditMenu.Command, for misspelling: EditMenu.Misspelling) -> Bool {
        guard let speller = Self.speller, let field = painter.field, field.edit[misspelling.range] == misspelling.word else { return false }
        switch command {
        case let .guess(word): replace(misspelling.range, with: word, in: field)
        case .ignoreSpelling: speller.ignore(misspelling.word)
        case .learnSpelling: speller.learn(misspelling.word)
        default: return false
        }
        return true
    }
}
#endif
