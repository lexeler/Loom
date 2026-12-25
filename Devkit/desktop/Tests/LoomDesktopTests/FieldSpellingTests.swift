#if LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import LoomSpelling
import XCTest

final class FieldSpellingTests: XCTestCase {
    private var size = CGSize(width: 400, height: 560)

    override func setUp() {
        super.setUp()
        prepareDesktopText()
    }

    override func tearDown() {
        Screen.speller = nil
        super.tearDown()
    }

    private func checker(work: @escaping LoomSpellingChecker.Work = { find, done in done(find()) }, _ asked: @escaping () -> Void = {}) throws -> LoomSpellingChecker {
        let words = try XCTUnwrap(LoomSpellingDictionary(affixes: Array("SET UTF-8\nTRY aehlorstw\nSFX S Y 1\nSFX S 0 s .\n".utf8), words: Array("3\nhello\nworld/S\nthe\n".utf8)))
        return LoomSpellingChecker(work: work) { script, done in
            asked()
            if script == .latin { done([words]) }
        }
    }

    private func open(_ modifiers: String = ".lineLimit(5)", speller: LoomSpellingChecker? = nil, width: String = "width: 400, ") throws -> (Screen, Field) {
        Screen.speller = try speller ?? checker()
        let source = "state text = \"\"\nVStack { TextField(\"Message\", text: $text).id(\"name\")\(modifiers).frame(\(width)height: 90); TextField(\"Other\").id(\"other\") }"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        draw(screen)
        XCTAssertTrue(screen.focus(on: "name"))
        draw(screen)
        return (screen, try XCTUnwrap(screen.painter.field))
    }

    private func draw(_ screen: Screen) { screen.frame(size, scale: 1, time: 0) }

    private func type(_ text: String, _ screen: Screen, _ field: Field) {
        for letter in text {
            screen.edit(0, session: field.session, range: nil, text: String(letter), selected: nil)
            draw(screen)
        }
    }

    private func menu(_ screen: Screen, _ field: Field, at offset: Int) throws -> EditMenu {
        let caret = try XCTUnwrap(screen.caret(field.session, offset..<offset))
        let p = CGPoint(x: caret.minX + 1, y: caret.midY)
        screen.down(p, button: 1, clicks: 1, modifiers: 0)
        screen.up(p, button: 1, clicks: 1, modifiers: 0)
        draw(screen)
        return try XCTUnwrap(screen.openMenu)
    }

    func testAWordIsMarkedWhenTheCaretLeavesIt() throws {
        let (screen, field) = try open()
        type("hello wrold", screen, field)
        XCTAssertEqual(field.spelling.marks, [])
        type(",", screen, field)
        XCTAssertEqual(field.spelling.marks, [6..<11])
        type(" teh", screen, field)
        XCTAssertEqual(field.spelling.marks, [6..<11])
        screen.key("home", modifiers: 0)
        draw(screen)
        XCTAssertEqual(field.spelling.marks, [6..<11, 13..<16])
    }

    func testAMarkGoesAwayWhileTheWordIsTypedOnAndMovesWithTheText() throws {
        let (screen, field) = try open()
        type("wrold hello ", screen, field)
        field.place(FieldSpot(offset: 5, line: 0))
        type("s", screen, field)
        XCTAssertEqual(field.spelling.marks, [])
        type(" ", screen, field)
        XCTAssertEqual(field.spelling.marks, [0..<6])
        field.place(FieldSpot(offset: 0, line: 0))
        type("the ", screen, field)
        XCTAssertEqual(field.spelling.marks, [])
        screen.key("end", modifiers: 0)
        draw(screen)
        XCTAssertEqual(field.spelling.marks, [4..<10])
    }

    func testDeletingChecksAtOnceLikeTheMacEditor() throws {
        let (screen, field) = try open()
        type("worlds hello", screen, field)
        field.place(FieldSpot(offset: 6, line: 0))
        for _ in 0..<2 { screen.key("backspace", modifiers: 0) }
        draw(screen)
        XCTAssertEqual(field.edit.text, "worl hello")
        XCTAssertEqual(field.spelling.marks, [0..<4])
    }

    private func layout(_ screen: Screen, _ field: Field) throws -> FieldLayout {
        try FieldLayout(XCTUnwrap(field.element), screen.type, field: field, texts: screen.painter.texts)
    }

    private func assertVisibleWordsAreChecked(_ screen: Screen, _ field: Field, _ step: String, wrong most: Int = 2, line: UInt = #line) throws {
        for _ in 0..<8 where try field.spelling.waits(in: layout(screen, field).visible) { draw(screen) }
        let seen = try layout(screen, field).visible, all = try XCTUnwrap(Screen.speller).misspellings(in: field.edit.text).filter { $0.overlaps(seen) }
        XCTAssertEqual(field.spelling.marks.filter { $0.overlaps(seen) }, all, step, line: line)
        XCTAssertGreaterThan(all.count, most, step, line: line)
        XCTAssertGreaterThan(try XCTUnwrap(screen.painter.wake), 0.1, step, line: line)
    }

    func testOnlyTheVisibleLinesOfALongTextAreChecked() throws {
        for part in ["hello wrold ", "hello wrold teh\n", "привет wrold 👍 "] {
            let (screen, field) = try open()
            screen.paste(String(repeating: part, count: 5_000))
            draw(screen)
            try assertVisibleWordsAreChecked(screen, field, "paste")
            let overflow = try layout(screen, field).overflow
            for share in [0, 0.5, 0.501, 1, 0.25] {
                field.scroll = overflow * share
                draw(screen)
                try assertVisibleWordsAreChecked(screen, field, "scroll to \(share)")
            }
            XCTAssertLessThan(field.spelling.marks.count, 1_000)
            XCTAssertTrue(field.spelling.isPending)
        }
    }

    func testVisibleMarksFollowChangesOutsideTheVisibleLines() throws {
        let (screen, field) = try open(".lineLimit(5).fillWidth()", width: "")
        screen.paste(String(repeating: "hello wrold teh the ", count: 2_000))
        draw(screen)
        let middle = try layout(screen, field).overflow / 2
        func look(_ step: String, line: UInt = #line) throws {
            draw(screen)
            field.scroll = middle
            draw(screen)
            try assertVisibleWordsAreChecked(screen, field, step, line: line)
            XCTAssertEqual(field.scroll, middle, step, line: line)
            XCTAssertGreaterThan(try layout(screen, field).visible.lowerBound, 1_000, step, line: line)
        }
        try look("scroll")
        for (text, range) in [("wrold, teh", 0..<0), ("", 30..<4_011), ("\n\nhelo\n", 100..<100), ("the", 7..<9)] {
            field.edit.replace(range, with: text, as: .other)
            try look("replace \(range)")
        }
        for _ in 0..<4 {
            field.edit.revert()
            try look("undo")
        }
        field.edit.redo()
        try look("redo")
        for width in [150.0, 220, 400] {
            size.width = width
            try look("width \(width)")
            XCTAssertEqual(try Double(XCTUnwrap(field.element).frame.width), width)
        }
        let speller = try XCTUnwrap(Screen.speller)
        speller.ignore("teh")
        draw(screen)
        var seen = try layout(screen, field).visible
        XCTAssertEqual(Set(field.spelling.marks.filter { $0.overlaps(seen) }.map { field.edit[$0] }), ["wrold"])
        speller.learn("wrold")
        draw(screen)
        seen = try layout(screen, field).visible
        XCTAssertFalse(field.spelling.marks.contains { $0.overlaps(seen) })
    }

    func testWithoutADictionaryAPastedTextAsksForNoFrames() throws {
        let (screen, field) = try open(speller: LoomSpellingChecker { _, done in done([]) })
        screen.paste(String(repeating: "hello wrold ", count: 5_000))
        draw(screen)
        XCTAssertFalse(try field.spelling.waits(in: layout(screen, field).visible))
        XCTAssertGreaterThan(try XCTUnwrap(screen.painter.wake), 0.1)
        XCTAssertEqual(field.spelling.marks, [])
    }

    func testAnEmptyFieldWithALongHintIsDrawn() throws {
        Screen.speller = try checker()
        let hint = String(repeating: "a hint of many lines ", count: 20)
        let source = "state text = \"\"\nVStack { TextField(\"\(hint)\", text: $text).id(\"name\").lineLimit(40).frame(width: 120, height: 40) }"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        draw(screen)
        XCTAssertTrue(screen.focus(on: "name"))
        draw(screen)
        let field = try XCTUnwrap(screen.painter.field)
        XCTAssertGreaterThan(try layout(screen, field).block.lines, 8)
        XCTAssertEqual(try layout(screen, field).visible, 0..<0)
        type("wrold ", screen, field)
        XCTAssertEqual(field.spelling.marks, [0..<5])
    }

    func testAPrefixAndASuffixOfManyLinesDoNotCountAsText() throws {
        let long = String(repeating: "many words ", count: 40)
        for modifiers in [".prefix(\"\(long)\")", ".suffix(\"\(long)\")"] {
            let (screen, field) = try open(".lineLimit(5)\(modifiers)")
            type("hello wrold ", screen, field)
            for scroll in [0, 1_000.0] {
                field.scroll = scroll
                draw(screen)
                let seen = try layout(screen, field).visible
                XCTAssertTrue((0...12).contains(seen.lowerBound) && (0...12).contains(seen.upperBound), "\(seen)")
            }
            XCTAssertEqual(field.spelling.marks, [6..<11])
        }
    }

    func testMarksAreThoseOfTheWholeTextAfterAnyEdits() throws {
        let checker = try checker(), long = String(repeating: "hello wrold ", count: 90), run = String(repeating: "wrold,", count: 30), pieces = [long, long + "teh", run, run + run, "wrold", " ", "hello", ",", "-", "teh", "@", "\n", "the", "'", ".", "é", "👍", "s"]
        _ = checker.misspellings(in: "a hello")
        var state: UInt64 = 0x5EED
        func random(_ limit: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(max(1, limit)))
        }
        for _ in 0..<40 {
            var edit = LoomTextEdit(multiline: true), spelling = FieldSpelling()
            for _ in 0..<60 {
                let start = random(edit.length + 1), length = random(3) == 0 ? random(8) : 0
                switch random(8) {
                case 0: edit.place(start)
                case 1: edit.revert()
                case 2: edit.redo()
                default: edit.replace(start..<min(edit.length, start + length), with: pieces[random(pieces.count)], as: random(2) == 0 ? .typing : .other)
                }
                if random(3) > 0 {
                    let from = random(edit.length + 1)
                    spelling.update(edit, checker, seen: random(2) == 0 ? 0..<Int.max : from..<from + random(400))
                }
                if edit.length > 6_000 { edit.replace(0..<random(edit.length), with: "") }
            }
            spelling.update(edit, checker, isLeft: true)
            while spelling.isPending { spelling.update(edit, checker, isLeft: true) }
            XCTAssertEqual(spelling.marks, checker.misspellings(in: edit.text), edit.text.debugDescription)
        }
    }

    func testMarkedTextOfAnInputMethodWaits() throws {
        let (screen, field) = try open()
        type("wrold hello ", screen, field)
        field.place(FieldSpot(offset: 0, line: 0))
        screen.edit(1, session: field.session, range: nil, text: "teh", selected: nil)
        draw(screen)
        XCTAssertEqual(field.edit.marked, 0..<3)
        XCTAssertEqual(field.spelling.marks, [])
        screen.edit(1, session: field.session, range: nil, text: "teh ", selected: nil)
        draw(screen)
        XCTAssertEqual(field.spelling.marks, [])
        screen.edit(0, session: field.session, range: nil, text: "teh", selected: nil)
        draw(screen)
        XCTAssertEqual(field.edit.text, "tehwrold hello ")
        XCTAssertEqual(field.spelling.marks, [])
        type(" ", screen, field)
        XCTAssertEqual(field.spelling.marks, [0..<3])
        screen.key("end", modifiers: 0)
        draw(screen)
        XCTAssertEqual(field.spelling.marks, [0..<3, 4..<9])
    }

    func testOnlyFieldsWithSeveralLinesAndNoSecretAreChecked() throws {
        for modifiers in ["", ".lineLimit(5).secure()"] {
            var asked = 0
            let (screen, field) = try open(modifiers, speller: checker { asked += 1 })
            type("wrold ", screen, field)
            XCTAssertEqual(field.spelling.marks, [], modifiers)
            XCTAssertEqual(asked, 0, modifiers)
            XCTAssertEqual(try menu(screen, field, at: 2).rows.first?.command, .undo, modifiers)
        }
    }

    func testMarksStayWhenTheFieldLosesTheFocusAndComeBack() throws {
        let (screen, field) = try open()
        type("hello wrold", screen, field)
        XCTAssertTrue(screen.focus(on: "other"))
        draw(screen)
        XCTAssertEqual(screen.painter.leftFields.map(\.spelling.marks), [[6..<11]])
        XCTAssertTrue(screen.focus(on: "name"))
        draw(screen)
        XCTAssertTrue(screen.painter.leftFields.isEmpty)
        XCTAssertEqual(screen.painter.field?.spelling.marks, [6..<11])
    }

    func testMarksStayInEveryFieldThatLostTheFocus() throws {
        let names = ["one", "two", "three"]
        Screen.speller = try checker()
        let source = "state one = \"\"\nstate two = \"\"\nstate three = \"\"\nVStack { " + names.map { "TextField(\"Message\", text: $\($0)).id(\"\($0)\").lineLimit(5).frame(width: 400, height: 60)" }.joined(separator: "; ") + " }"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        draw(screen)
        for _ in 0..<2 {
            for name in names {
                XCTAssertTrue(screen.focus(on: name))
                draw(screen)
                try type("wrold ", screen, XCTUnwrap(screen.painter.field))
            }
        }
        XCTAssertEqual(screen.painter.leftFields.map(\.spelling.marks), [[0..<5, 6..<11], [0..<5, 6..<11]])
        XCTAssertEqual(screen.painter.field?.spelling.marks, [0..<5, 6..<11])
    }

    func testDotsLieUnderTheWord() throws {
        let (screen, field) = try open()
        type("hello wrold hello", screen, field)
        let e = try XCTUnwrap(field.element), layout = FieldLayout(e, screen.type, field: field, texts: screen.painter.texts)
        let word = try XCTUnwrap(layout.rects(6..<11).first), dots = layout.dots(under: [6..<11])
        XCTAssertGreaterThan(dots.count, 3)
        for dot in dots {
            XCTAssertGreaterThanOrEqual(dot.minX, word.minX)
            XCTAssertLessThanOrEqual(dot.maxX, word.maxX + 0.01)
            XCTAssertGreaterThan(dot.minY, word.minY + CGFloat(layout.block.ascent) - 1)
            XCTAssertLessThanOrEqual(dot.maxY, word.maxY + 0.01)
        }
    }

    func testEveryMarkOnAVisibleLineHasDotsAndNoOther() throws {
        for part in ["hello wrold teh ", "\u{5E9}\u{5DC}\u{5D5}\u{5DD} wrold \u{5E2}\u{5D5}\u{5DC}\u{5DD} ", "hello \u{5E9}\u{5DC}\u{5D5}\u{5DD} \u{5E2}\u{5D5}\u{5DC}\u{5DD} "] {
            let (screen, field) = try open()
            screen.paste(String(repeating: part, count: 40))
            draw(screen)
            let e = try XCTUnwrap(field.element), words = LoomSpellingWord.words(in: Array(field.edit.text.utf16), 0..<field.edit.length).map(\.range)
            XCTAssertGreaterThan(words.count, 70)
            var shown = 0
            for scroll in stride(from: 0.0, through: FieldLayout(e, screen.type, field: field, texts: screen.painter.texts).overflow, by: 7) {
                field.scroll = scroll
                let layout = FieldLayout(e, screen.type, field: field, texts: screen.painter.texts)
                for word in words {
                    let isVisible = layout.rects(word).contains { $0.maxY > layout.area.minY && $0.minY < layout.area.maxY }
                    XCTAssertEqual(!layout.dots(under: [word]).isEmpty, isVisible, "\(word) at \(scroll)")
                    shown += isVisible ? 1 : 0
                }
            }
            XCTAssertGreaterThan(shown, 100)
        }
    }

    func testTheMenuOpensWholeWhenTheGuessesAreFound() throws {
        var answers: [() -> Void] = []
        let (screen, field) = try open(speller: checker(work: { find, done in answers.append { done(find()) } }))
        type("hello wrold ", screen, field)
        let waiting = try menu(screen, field, at: 8)
        XCTAssertFalse(waiting.isReady)
        XCTAssertEqual(answers.count, 1)
        XCTAssertGreaterThan(screen.accessNodes().filter { $0.role != .menuItem }.count, 0)
        XCTAssertEqual(screen.accessNodes().filter { $0.role == .menuItem }.count, 0)
        type("x", screen, field)
        for key in ["down", "return", "space"] { screen.key(key, modifiers: 0) }
        draw(screen)
        XCTAssertEqual(field.edit.text, "hello wrold ")
        XCTAssertEqual(screen.openMenu?.isReady, false)
        answers.removeFirst()()
        draw(screen)
        let menu = try XCTUnwrap(screen.openMenu)
        XCTAssertTrue(menu.isReady)
        XCTAssertNil(menu.selected)
        XCTAssertEqual(menu.rows.first?.command, .guess("world"))
        XCTAssertGreaterThan(screen.accessNodes().filter { $0.role == .menuItem }.count, 5)
        screen.choose(.guess("world"))
        XCTAssertEqual(field.edit.text, "hello world ")
    }

    func testLateGuessesDoNotOpenAClosedMenu() throws {
        var answers: [() -> Void] = []
        let (screen, field) = try open(speller: checker(work: { find, done in answers.append { done(find()) } }))
        type("hello wrold teh ", screen, field)
        _ = try menu(screen, field, at: 8)
        screen.key("escape", modifiers: 0)
        draw(screen)
        XCTAssertNil(screen.openMenu)
        XCTAssertNil(screen.closingMenu)
        _ = try menu(screen, field, at: 14)
        answers.removeFirst()()
        XCTAssertEqual(screen.openMenu?.isReady, false)
        answers.removeFirst()()
        XCTAssertEqual(screen.openMenu?.misspelling?.word, "teh")
        screen.key("escape", modifiers: 0)
        _ = try menu(screen, field, at: 8)
        XCTAssertTrue(screen.focus(on: "other"))
        answers.removeFirst()()
        XCTAssertNil(screen.openMenu)
    }

    func testAClosedMenuStopsItsSearch() throws {
        var searches: [() -> [String]] = []
        let (screen, field) = try open(speller: checker(work: { find, _ in searches.append(find) }))
        type("hello wrold ", screen, field)
        _ = try menu(screen, field, at: 8)
        XCTAssertEqual(searches[0](), ["world", "worlds"])
        screen.key("escape", modifiers: 0)
        draw(screen)
        _ = try menu(screen, field, at: 8)
        XCTAssertEqual(searches.map { $0() }, [[], ["world", "worlds"]])
    }

    func testMarksStayWhileALongTextIsCheckedAgain() throws {
        let checker = try checker(), text = String(repeating: "hello wrold teh ", count: 800)
        var edit = LoomTextEdit(multiline: true), spelling = FieldSpelling()
        edit.replace(with: text)
        repeat { spelling.update(edit, checker, isLeft: true) } while spelling.isPending
        XCTAssertEqual(spelling.marks.count, 1_600)
        checker.ignore("teh")
        spelling.update(edit, checker, isLeft: true)
        XCTAssertTrue(spelling.isPending)
        XCTAssertGreaterThan(spelling.marks.count, 1_200)
        while spelling.isPending { spelling.update(edit, checker, isLeft: true) }
        XCTAssertEqual(spelling.marks, checker.misspellings(in: text))
        XCTAssertEqual(spelling.marks.count, 800)
    }

    func testAGuessReplacesTheWordInOneStep() throws {
        let (screen, field) = try open()
        type("hello wrold ", screen, field)
        let menu = try menu(screen, field, at: 8)
        XCTAssertEqual(menu.rows.first?.command, .guess("world"))
        XCTAssertEqual(menu.rows.map(\.command).suffix(7), EditMenu.Command.editing[...])
        let row = try XCTUnwrap(menu.rows.first).frame
        XCTAssertEqual(menu.command(at: CGPoint(x: row.midX, y: row.midY)), .guess("world"))
        screen.choose(.guess("world"))
        draw(screen)
        XCTAssertEqual(field.edit.text, "hello world ")
        XCTAssertEqual(field.spelling.marks, [])
        screen.key("z", modifiers: 0)
        draw(screen)
        XCTAssertEqual(field.edit.text, "hello wrold ")
        XCTAssertEqual(field.spelling.marks, [6..<11])
    }

    func testTheMenuOfAWrongWordIsInTheLanguageOfTheApp() throws {
        let (screen, field) = try open()
        screen.environment.fallback = DefaultEnvironment(strings: ["VoiceOver.Common.Undo": "Отменить", "uRl-iY-unG.title": "Вырезать", "Ruw-6m-B2m.title": "Выделить весь текст этого поля"])
        type("hello wrold ", screen, field)
        let menu = try menu(screen, field, at: 8), words = ["world", "worlds", "Ignore Spelling", "Learn Spelling", "Отменить", "Redo", "Вырезать", "Copy", "Paste", "Delete", "Выделить весь текст этого поля"]
        XCTAssertEqual(screen.accessNodes().map(\.label), words)
        XCTAssertGreaterThan(menu.frame.width, 160)
    }

    func testTheMenuOfASelectedWordOffersCorrections() throws {
        let (screen, field) = try open()
        type("hello wrold ", screen, field)
        field.edit.select(6..<11)
        XCTAssertEqual(try menu(screen, field, at: 8).rows.first?.command, .guess("world"))
    }

    func testIgnoreAndLearnTakeTheMarkAway() throws {
        for command in [EditMenu.Command.ignoreSpelling, .learnSpelling] {
            let (screen, field) = try open()
            type("wrold hello ", screen, field)
            XCTAssertTrue(try menu(screen, field, at: 2).rows.contains { $0.command == command })
            screen.choose(command)
            draw(screen)
            XCTAssertEqual(field.edit.text, "wrold hello ")
            XCTAssertEqual(field.spelling.marks, [])
        }
    }

    func testARightWordHasThePlainMenu() throws {
        let (screen, field) = try open()
        type("hello wrold ", screen, field)
        let menu = try menu(screen, field, at: 2)
        XCTAssertEqual(menu.rows.map(\.command), EditMenu.Command.editing)
        XCTAssertEqual(menu.frame.width, EditMenu.width)
    }

    func testNoGuessesCannotBeChosen() throws {
        let (screen, field) = try open()
        type("qqqqqqqq hello ", screen, field)
        let menu = try menu(screen, field, at: 3), row = try XCTUnwrap(menu.rows.first)
        XCTAssertEqual(row.command, .noGuesses)
        XCTAssertNil(menu.command(at: CGPoint(x: row.frame.midX, y: row.frame.midY)))
        screen.choose(.noGuesses)
        XCTAssertEqual(field.edit.text, "qqqqqqqq hello ")
    }

    func testTheMenuKeepsItsLastRowInsideASmallWindow() throws {
        let words = (0..<20).map { "wa\(String(UnicodeScalar(UInt8(97 + $0))))d" }.joined(separator: "\n")
        let many = try XCTUnwrap(LoomSpellingDictionary(affixes: Array("SET UTF-8\nTRY abcdefghijklmnopqrst\n".utf8), words: Array("20\n\(words)\n".utf8)))
        Screen.speller = LoomSpellingChecker { _, done in done([many]) }
        let small = CGSize(width: 300, height: 360)
        let screen = try Screen(document: LoomCompiler.compile("TextField(\"Message\").id(\"name\").lineLimit(5).frame(width: 300, height: 90)"), title: "", size: small, state: [:])
        screen.frame(small, scale: 1, time: 0)
        XCTAssertTrue(screen.focus(on: "name"))
        let field = try XCTUnwrap(screen.painter.field)
        for letter in "wazd " { screen.edit(0, session: field.session, range: nil, text: String(letter), selected: nil) }
        screen.frame(small, scale: 1, time: 0)
        screen.down(CGPoint(x: 20, y: 14), button: 1, clicks: 1, modifiers: 0)
        let menu = try XCTUnwrap(screen.openMenu), last = try XCTUnwrap(menu.rows.last)
        XCTAssertEqual(last.command, .selectAll)
        XCTAssertLessThanOrEqual(last.frame.maxY, small.height)
        XCTAssertGreaterThan(menu.rows.count, EditMenu.Command.editing.count + 2)
    }
}
#endif
