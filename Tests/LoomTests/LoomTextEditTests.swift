import LoomCore
import XCTest

final class LoomTextEditTests: XCTestCase {
    private let family = "👨‍👩‍👧"

    func testOffsetsConvertBetweenUnits() {
        let edit = LoomTextEdit("aé日\(family)e\u{301}")
        XCTAssertEqual(edit.length, 13)
        XCTAssertEqual([0, 1, 2, 3, 11, 12, 13].map(edit.bytes(before:)), [0, 1, 3, 6, 24, 25, 27])
        XCTAssertEqual([0, 1, 3, 6, 24, 25, 27].map(edit.offset(byte:)), [0, 1, 2, 3, 11, 12, 13])
        XCTAssertEqual([0, 1, 2, 3, 7, 11, 12, 13].map(edit.characters(before:)), [0, 1, 2, 3, 3, 4, 4, 5])
        XCTAssertEqual((0...6).map(edit.offset(character:)), [0, 1, 2, 3, 11, 13, 13])
        for offset in 0...edit.length {
            let snapped = edit.snapped(offset)
            XCTAssertEqual(edit.offset(byte: edit.bytes(before: offset)), snapped)
        }
    }

    func testOffsetsNeverSplitScalars() {
        let edit = LoomTextEdit("a😀b")
        XCTAssertEqual((-1...5).map(edit.snapped), [0, 0, 1, 1, 3, 4, 4])
        XCTAssertEqual(edit.offset(byte: 3), 1)
        XCTAssertEqual(edit[2..<3], "😀")
        XCTAssertEqual(edit[2..<2], "")
        XCTAssertEqual(edit[3..<900], "b")
    }

    func testWordsAreTheSameFromEveryOffset() {
        let parts = ["go", " ", "\n", "й", "и\u{306}", "'", ".", ",", "7", "_", "👍🏽", family, "🇷🇺", "\u{301}", "\u{5D0}", "\"", "\u{915}\u{94D}", "\u{937}", "\r\n", "\t"]
        for step in [3, 7, 9, 11, 13, 17] {
            let edit = LoomTextEdit((0..<40).map { parts[($0 * step + $0 / 7) % parts.count] }.joined(), multiline: true)
            let characters = Array(edit.text)
            func kind(_ at: Int) -> Int {
                characters[at].isNewline ? 0 : LoomTextEdit.isWord(characters, at) ? 1 : characters[at].isWhitespace ? 2 : 3
            }
            for offset in 0...edit.length {
                let snapped = edit.snapped(offset), first = edit.characters(before: offset)
                var right = first, left = edit.character(at: offset) < snapped ? first + 1 : first
                let kinds = characters.indices.map { LoomTextEdit.wordKind(characters, $0) }
                right += kinds[right...].prefix { $0 == 0 }.count
                right += kinds[right...].prefix { $0 == kinds[right] }.count
                left -= kinds[..<left].reversed().prefix { $0 == 0 }.count
                left -= kinds[..<left].reversed().prefix { $0 == kinds[left - 1] }.count
                XCTAssertEqual(edit.word(from: offset, forward: true), edit.offset(character: right))
                XCTAssertEqual(edit.word(from: offset, forward: false), edit.offset(character: left))
                var start = first
                if start == characters.count || kind(start) == 0 { start -= 1 }
                guard start >= 0, kind(start) != 0 else {
                    XCTAssertEqual(edit.word(at: offset), snapped..<snapped)
                    continue
                }
                let found = kind(start)
                var end = start + 1
                while start > 0, kind(start - 1) == found { start -= 1 }
                while end < characters.count, kind(end) == found { end += 1 }
                XCTAssertEqual(edit.word(at: offset), edit.offset(character: start)..<edit.offset(character: end))
            }
        }
    }

    func testTheLimitCountsCharactersAndNotUnits() {
        var edit = LoomTextEdit("\(family)\(family)", limit: 4)
        edit.replace(with: "abc")
        XCTAssertEqual(edit.text, "\(family)\(family)ab")
        edit.replace(with: "\u{301}")
        XCTAssertEqual(edit.text, "\(family)\(family)ab\u{301}")
        edit.replace(0..<8, with: "xy")
        XCTAssertEqual(edit.text, "x\(family)ab\u{301}")
        XCTAssertEqual(edit.caret, 1)
        edit.replace(0..<1, with: "")
        edit.replace(edit.length..<edit.length, with: "c")
        XCTAssertEqual(edit.text, "\(family)ab\u{301}c")
    }

    func testAnEquivalentSpellingIsAnotherText() {
        var edit = LoomTextEdit("e\u{301}\u{323}")
        edit.replace(0..<3, with: "e\u{323}\u{301}")
        XCTAssertEqual(edit.undoDepth, 1)
        edit.reset("e\u{323}\u{301}")
        XCTAssertEqual(edit.undoDepth, 1)
        edit.reset("e\u{301}\u{323}")
        XCTAssertEqual(Array(edit.text.unicodeScalars), ["e", "\u{301}", "\u{323}"])
        XCTAssertEqual(edit.undoDepth, 0)
    }

    func testMovementKeepsCharactersWhole() {
        let edit = LoomTextEdit("e\u{301}\(family)x")
        XCTAssertEqual(edit.length, 11)
        XCTAssertEqual([11, 10, 5, 2, 1, 0].map(edit.before), [10, 2, 2, 0, 0, 0])
        XCTAssertEqual([0, 1, 2, 5, 10, 11].map(edit.after), [2, 2, 10, 10, 11, 11])
        let words = LoomTextEdit("one two, три")
        XCTAssertEqual(words.word(from: 12, forward: false), 9)
        XCTAssertEqual(words.word(from: 9, forward: false), 4)
        XCTAssertEqual(words.word(from: 3, forward: true), 7)
    }

    func testARunOfEmojiIsAWordOfItsOwn() {
        let mixed = "ab 👍🏽\(family)🇷🇺, cd ❤️"
        for (text, start, forward, end) in [("qqab 😀😀", 7, false, 5), ("qqab 😀😀", 5, false, 0), ("😀😀", 2, false, 0), ("cd😀", 3, false, 2), ("one, two", 3, true, 8),
                                            (mixed, 3, true, 6), (mixed, 6, true, 10), (mixed, 12, false, 11), (mixed, 8, false, 3)] {
            let edit = LoomTextEdit(text)
            XCTAssertEqual(edit.word(from: edit.offset(character: start), forward: forward), edit.offset(character: end), "\(text) from \(start)")
        }
        XCTAssertFalse(["a", "7", "#", ",", " ", "\u{301}", "©"].map(Character.init).contains(where: LoomTextEdit.isEmoji))
        XCTAssertTrue(["😀", "👍🏽", "🇷🇺", "❤️", family].map(Character.init).allSatisfy(LoomTextEdit.isEmoji))
    }

    func testOneBackspaceErasesASignOfASyllableAndAWholeEmoji() {
        let kept: KeyValuePairs = [
            "\u{928}\u{92E}\u{938}\u{94D}\u{924}\u{947}": 5, "\u{915}\u{94D}\u{200D}\u{937}": 3, "\u{915}\u{94D}\u{200D}": 1, "\u{995}\u{9CD}\u{9B7}\u{9BF}": 3,
            "\u{BA8}\u{BBF}": 1, "\u{E17}\u{E35}\u{E48}": 2, "\u{1019}\u{103C}\u{1014}\u{103A}": 3, "\u{1781}\u{17D2}\u{1798}\u{17C2}": 3,
            "\u{645}\u{651}\u{64E}": 2, "\u{644}\u{627}": 1, "\u{645}\u{6CC}\u{200C}": 2, "\u{5E9}\u{5C1}\u{5B8}": 2, "\u{5D0}\u{301}": 0,
            "\u{1112}\u{1161}\u{11AB}": 0, "a\u{302}\u{301}": 0, "1\u{FE0F}\u{20E3}": 0, "\u{2764}\u{FE0F}": 0, "👍🏽": 0, "🇷🇺": 0, family: 0, "a\r\n": 1, "": 0,
        ]
        for (text, units) in kept {
            var edit = LoomTextEdit(text, multiline: true)
            _ = edit.replace(edit.erased(before: edit.caret)..<edit.caret, with: "", as: .deleting)
            XCTAssertEqual(edit.length, units, text)
        }
    }

    private let letters = ["a", "👨‍👩‍👧", "🇩🇪", "🇫🇷", "\r\n", "\u{1100}\u{1161}\u{11A8}", "e\u{301}", "ש", "😀"]

    func testEveryOffsetInALetterCountsTheLettersBeforeIt() {
        let edit = LoomTextEdit(letters.joined())
        var start = 0
        for (index, letter) in letters.enumerated() {
            let end = start + letter.utf16.count
            for offset in start..<end {
                XCTAssertEqual(edit.characters(before: offset), index, "\(letter) \(offset)")
                XCTAssertEqual(edit.character(at: offset), start, "\(letter) \(offset)")
            }
            start = end
        }
        XCTAssertEqual([start, start + 5].map(edit.characters(before:)), [letters.count, letters.count])
        XCTAssertEqual([start, start + 5].map(edit.character(at:)), [start, start])
    }

    func testStepsFromEveryOffsetEndBetweenLetters() {
        let edit = LoomTextEdit(letters.joined())
        var start = 0, previous = 0
        for letter in letters {
            let end = start + letter.utf16.count
            for offset in start..<end {
                XCTAssertEqual(edit.after(offset), end, "\(letter) \(offset)")
                XCTAssertEqual(edit.before(offset), edit.snapped(offset) == start ? previous : start, "\(letter) \(offset)")
            }
            (previous, start) = (start, end)
        }
        XCTAssertEqual([start, start + 5].map(edit.after), [start, start])
        XCTAssertEqual([start, start + 5].map(edit.before), [previous, previous])
    }

    func testWordMovementFromInsideACombiningCharacter() {
        var shortWord = LoomTextEdit("one \u{301}")
        shortWord.place(4)
        shortWord.replace(with: "e")
        XCTAssertEqual(shortWord.caret, 5)
        XCTAssertEqual(shortWord.word(from: shortWord.caret, forward: false), 4)
        XCTAssertEqual(shortWord.word(from: shortWord.caret, forward: true), 6)
        shortWord.place(4)
        XCTAssertEqual(shortWord.word(from: shortWord.caret, forward: false), 0)

        var longerWord = LoomTextEdit("one cafe\u{301}teria")
        longerWord.place(8)
        XCTAssertEqual(longerWord.caret, 8)
        XCTAssertEqual(longerWord.word(from: longerWord.caret, forward: false), 4)
        XCTAssertEqual(longerWord.word(from: longerWord.caret, forward: true), 14)
    }

    func testWordAtOffsetHoldsTheCharacterAfterIt() {
        let words = LoomTextEdit("one two, три")
        XCTAssertEqual([0, 2, 3, 4, 6, 7, 9, 11].map(words.word(at:)), [0..<3, 0..<3, 3..<4, 4..<7, 4..<7, 7..<8, 9..<12, 9..<12])
        XCTAssertEqual([12, 99].map(words.word(at:)), [9..<12, 9..<12])
        XCTAssertEqual(LoomTextEdit("a   b").word(at: 2), 1..<4)
        XCTAssertEqual(LoomTextEdit("a ... b").word(at: 3), 2..<5)
        XCTAssertEqual(LoomTextEdit("").word(at: 0), 0..<0)
    }

    func testWordAtOffsetStaysOnItsLineAndKeepsCharactersWhole() {
        let lines = LoomTextEdit("one\ntwo\n\n")
        XCTAssertEqual([3, 4, 7, 8, 9].map(lines.word(at:)), [0..<3, 4..<7, 4..<7, 8..<8, 9..<9])
        XCTAssertEqual(LoomTextEdit("\none").word(at: 0), 0..<0)
        XCTAssertEqual(LoomTextEdit("go \(family) e\u{301}t").word(at: 12), 12..<15)
        XCTAssertEqual(LoomTextEdit("go \(family)").word(at: 3), 3..<11)
    }

    func testCombiningMarkCommittedAfterItsBase() {
        var edit = LoomTextEdit("e")
        edit.replace(with: "\u{301}")
        XCTAssertEqual(Array(edit.text.unicodeScalars).count, 2)
        XCTAssertEqual(edit.text.count, 1)
        XCTAssertEqual(edit.selection, 2..<2)
        edit.replace(with: "x")
        XCTAssertEqual(edit.text, "e\u{301}x")
    }

    func testDroppedTextIsOneUndoStep() {
        for (offset, copied, text, selection) in [(8, false, "two one three", 4..<8), (13, false, "two threeone ", 9..<13), (4, false, "one two three", 0..<4),
                                                  (8, true, "one two one three", 8..<12), (0, true, "one one two three", 0..<4)] {
            var edit = LoomTextEdit("one two three")
            edit.select(0..<4)
            XCTAssertTrue(edit.drop("one ", at: offset, moving: copied ? nil : 0..<4))
            XCTAssertEqual(edit.text, text)
            XCTAssertEqual(edit.selection, selection, text)
            guard text != "one two three" else {
                XCTAssertEqual(edit.undoDepth, 0)
                continue
            }
            XCTAssertEqual(edit.undoDepth, 1)
            edit.revert()
            XCTAssertEqual(edit.text, "one two three")
            XCTAssertEqual(edit.selection, 0..<4)
        }
    }

    func testAPatternOfLatinDigitsTakesTheDigitsOfEveryScript() {
        var edit = LoomTextEdit("1")
        edit.allow = "[0-9.,]"
        XCTAssertTrue(edit.replace(with: "۲۳"))
        XCTAssertFalse(edit.replace(with: "٫"))
        XCTAssertTrue(edit.replace(with: ",٤"))
        XCTAssertFalse(edit.replace(with: "۵x"))
        XCTAssertEqual(edit.text, "123,4")
        XCTAssertEqual(edit.selection, 5..<5)
        edit.allow = ""
        XCTAssertTrue(edit.replace(with: "۵"))
        XCTAssertEqual(edit.text, "123,4۵")
    }

    func testDroppedTextNeverSplitsALetterAndIsNeverLost() {
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", text = "ab\(family)שלום", length = text.utf16.count
        for offset in 0...length {
            var edit = LoomTextEdit(text)
            XCTAssertTrue(edit.drop("x", at: offset))
            XCTAssertTrue(edit.text.contains(family), "\(offset)")
            XCTAssertEqual(edit.length, length + 1)
            var full = LoomTextEdit(text, limit: text.count)
            XCTAssertTrue(full.drop("ab", at: offset, moving: 0..<2))
            XCTAssertEqual(full.length, length)
            XCTAssertFalse(full.drop("x", at: offset))
            XCTAssertEqual(full.length, length)
        }
        var digits = LoomTextEdit("12")
        digits.allow = "[0-9]"
        XCTAssertFalse(digits.drop("x", at: 1))
        XCTAssertEqual(digits, { var edit = LoomTextEdit("12"); edit.allow = "[0-9]"; return edit }())
        var line = LoomTextEdit("ab")
        XCTAssertTrue(line.drop("x\ny", at: 1))
        XCTAssertEqual(line.text, "ax yb")
        line.mark(with: "に")
        XCTAssertFalse(line.drop("x", at: 0))
    }

    func testADropIntoAFieldWithLittleRoomCutsTheDroppedText() {
        var edit = LoomTextEdit("abc def", limit: 9)
        XCTAssertTrue(edit.drop("two ", at: 4))
        XCTAssertEqual(edit.text, "abc twdef")
        XCTAssertEqual(edit.selected, "tw")
        edit.revert()
        XCTAssertEqual(edit.text, "abc def")
    }

    func testPreeditThenCommitIsOneUndoStep() {
        var edit = LoomTextEdit("ab")
        edit.place(1)
        edit.mark(with: "に", selected: 1..<1)
        edit.mark(with: "にほん", selected: 3..<3)
        XCTAssertEqual(edit.text, "aにほんb")
        XCTAssertEqual(edit.marked, 1..<4)
        edit.mark(with: "日本", selected: 0..<2)
        XCTAssertEqual(edit.selection, 1..<3)
        edit.replace(with: "日本")
        XCTAssertEqual(edit.text, "a日本b")
        XCTAssertNil(edit.marked)
        XCTAssertEqual(edit.selection, 3..<3)
        XCTAssertEqual(edit.undoDepth, 1)
        edit.revert()
        XCTAssertEqual(edit.text, "ab")
        XCTAssertEqual(edit.selection, 1..<1)
    }

    func testCancelRestoresTextWithoutUndoStep() {
        for cancel in [{ $0.cancel() }, { $0.mark(with: "") }, { $0.replace(with: "") }, { $0.replace($0.marked, with: "") }] as [(inout LoomTextEdit) -> Void] {
            var edit = LoomTextEdit("ab")
            edit.place(1)
            edit.mark(with: "かんじ")
            cancel(&edit)
            XCTAssertEqual(edit.text, "ab")
            XCTAssertNil(edit.marked)
            XCTAssertEqual(edit.selection, 1..<1)
            XCTAssertEqual(edit.undoDepth, 0)
        }
    }

    func testCompositionOverSelection() {
        var edit = LoomTextEdit("hello world")
        edit.select(0..<5, reversed: true)
        edit.mark(with: "さ")
        XCTAssertEqual(edit.text, "さ world")
        edit.cancel()
        XCTAssertEqual(edit.text, " world")
        edit.revert()
        XCTAssertEqual(edit.text, "hello world")
        XCTAssertEqual(edit.selection, 0..<5)
        XCTAssertEqual(edit.caret, 0)
    }

    func testUndoDuringCompositionDropsIt() {
        var edit = LoomTextEdit()
        edit.replace(with: "a")
        edit.mark(with: "に")
        edit.revert()
        XCTAssertEqual(edit.text, "a")
        XCTAssertNil(edit.marked)
        edit.revert()
        XCTAssertEqual(edit.text, "")
    }

    func testBlurKeepsMarkedText() {
        var edit = LoomTextEdit("a")
        edit.mark(with: "にほ", selected: 1..<1)
        edit.unmark()
        XCTAssertEqual(edit.text, "aにほ")
        XCTAssertNil(edit.marked)
        XCTAssertEqual(edit.selection, 2..<2)
        XCTAssertEqual(edit.undoDepth, 1)
        edit.unmark()
        XCTAssertEqual(edit.undoDepth, 1)
    }

    func testReplacementAroundMarkedText() {
        var edit = LoomTextEdit("one two")
        edit.place(4)
        edit.mark(with: "に")
        edit.replace(0..<4, with: "")
        XCTAssertEqual(edit.text, "にtwo")
        XCTAssertEqual(edit.marked, 0..<1)
        XCTAssertEqual(edit.selection, 1..<1)
        edit.replace(1..<4, with: "")
        XCTAssertEqual(edit.marked, 0..<1)
        XCTAssertEqual(edit.selection, 1..<1)
        edit.replace(with: "二")
        XCTAssertEqual(edit.text, "二")
        XCTAssertEqual(edit.undoDepth, 1)
        edit.revert()
        XCTAssertEqual(edit.text, "one two")
    }

    func testReplacementRange() {
        var edit = LoomTextEdit("teh cat")
        edit.replace(0..<3, with: "the")
        XCTAssertEqual(edit.text, "the cat")
        XCTAssertEqual(edit.selection, 3..<3)
        edit.place(7)
        edit.replace(0..<4, with: "")
        XCTAssertEqual(edit.text, "cat")
        XCTAssertEqual(edit.selection, 3..<3)
        edit.compose(0..<3)
        edit.mark(with: "cab")
        edit.replace(with: "cab")
        XCTAssertEqual(edit.text, "cab")
        edit.replace(-5..<90, with: "")
        XCTAssertEqual(edit.text, "")
    }

    func testLimitAppliesToCommittedText() {
        var edit = LoomTextEdit("ab", limit: 3)
        edit.mark(with: "にほん")
        XCTAssertEqual(edit.text, "abにほん")
        edit.replace(with: "日本")
        XCTAssertEqual(edit.text, "ab日")
        edit.replace(with: "x")
        XCTAssertEqual(edit.text, "ab日")
        XCTAssertEqual(edit.undoDepth, 1)
        edit.replace(with: "\u{301}")
        XCTAssertEqual(edit.text.count, 3)
        XCTAssertEqual(edit.length, 4)
        edit.revert()
        edit.revert()
        edit.mark(with: "にほん")
        edit.unmark()
        XCTAssertEqual(edit.text, "abに")
        XCTAssertEqual(edit.selection, 3..<3)
    }

    func testLineBreaksAndControls() {
        var single = LoomTextEdit()
        single.replace(with: "a\r\nb\u{0}\u{8}c\n")
        XCTAssertEqual(single.text, "abc")
        var several = LoomTextEdit(multiline: true)
        several.replace(with: "a\r\nb\rc\n\u{7f}\t")
        XCTAssertEqual(several.text, "a\nb\nc\n\t")
    }

    func testFilteredPastePreservesSelectionAndRedo() {
        var edit = LoomTextEdit("hello world")
        edit.replace(with: "!")
        edit.revert()
        edit.select(6..<11, reversed: true)

        edit.replace(with: "\r\n")

        XCTAssertEqual(edit.text, "hello world")
        XCTAssertEqual(edit.anchor, 11)
        XCTAssertEqual(edit.caret, 6)
        XCTAssertEqual(edit.undoDepth, 0)
        edit.redo()
        XCTAssertEqual(edit.text, "hello world!")
    }

    func testPastingOnlyLineBreaksPreservesSelectionAndRedo() {
        var edit = LoomTextEdit("hello world")
        edit.replace(with: "!")
        edit.revert()
        edit.select(6..<11)
        let before = edit

        for breaks in ["\n", "\r\n\r\n", "\u{85}", "\u{2028}"] {
            edit.replace(with: edit.pasted(breaks))
            XCTAssertEqual(edit, before)
        }

        edit.multiline = true
        edit.replace(with: edit.pasted("\r\n"))
        XCTAssertEqual(edit.text, "hello \n")
    }

    func testFilteredMarkPreservesPreeditButEmptyMarkClearsIt() {
        var edit = LoomTextEdit("abc")
        edit.compose(1..<2)
        let before = edit

        edit.mark(with: "\r\n")
        XCTAssertEqual(edit, before)

        edit.mark(with: "")
        XCTAssertEqual(edit.text, "ac")
        XCTAssertNil(edit.marked)
        XCTAssertEqual(edit.selection, 1..<1)
        XCTAssertEqual(edit.undoDepth, 1)
        edit.revert()
        XCTAssertEqual(edit.text, "abc")
    }

    func testUnicodeLineBreaksAreNormalizedInBothFieldModes() {
        var single = LoomTextEdit()
        single.replace(with: "a\u{85}b\u{2028}c\u{2029}d")
        XCTAssertEqual(single.text, "abcd")
        XCTAssertEqual(single.caret, 4)
        XCTAssertEqual(single.selection, 4..<4)
        XCTAssertNil(single.marked)

        var several = LoomTextEdit(multiline: true)
        several.replace(with: "a\u{85}b\u{2028}c\u{2029}d")
        XCTAssertEqual(several.text, "a\nb\nc\nd")
        XCTAssertEqual(several.caret, 7)

        several.replace(with: "\r\u{85}\n\u{2028}\u{2029}")
        XCTAssertEqual(several.text, "a\nb\nc\nd\n\n\n\n\n")

        var composing = LoomTextEdit()
        composing.mark(with: "p\u{2028}q\u{85}r")
        XCTAssertEqual(composing.text, "pqr")
        XCTAssertEqual(composing.marked, 0..<3)
        composing.replace(with: "p\u{85}q")
        XCTAssertEqual(composing.text, "pq")
        XCTAssertNil(composing.marked)
        XCTAssertEqual(composing.selection, 2..<2)

        var markedMultiline = LoomTextEdit(multiline: true)
        markedMultiline.mark(with: "x\u{2029}y")
        XCTAssertEqual(markedMultiline.text, "x\ny")
        XCTAssertEqual(markedMultiline.marked, 0..<3)
    }

    func testExternalChangeEndsComposition() {
        var edit = LoomTextEdit("a😀")
        edit.mark(with: "に")
        edit.reset("b")
        XCTAssertNil(edit.marked)
        XCTAssertEqual(edit.selection, 1..<1)
        edit.revert()
        XCTAssertEqual(edit.text, "b")
    }

    func testEveryRandomEditKeepsRangesValid() {
        var random = SystemRandomNumberGenerator()
        let pieces = ["", "a", "é", "e\u{301}", "\u{301}", "に", "日本語", "😀", family, "🇯🇵", "\n", "\u{200d}"]
        var edit = LoomTextEdit(limit: 40, multiline: true)
        for _ in 0..<4_000 {
            let a = Int.random(in: -2...edit.length + 2, using: &random), b = Int.random(in: -2...edit.length + 2, using: &random)
            let range = Bool.random(using: &random) ? min(a, b)..<max(a, b) : nil
            let piece = pieces.randomElement(using: &random) ?? ""
            switch Int.random(in: 0..<8, using: &random) {
            case 0, 1: edit.replace(range, with: piece)
            case 2, 3: edit.mark(range, with: piece, selected: Bool.random(using: &random) ? 0..<1 : nil)
            case 4: edit.place(a, extending: Bool.random(using: &random))
            case 5: edit.unmark()
            case 6: edit.cancel()
            default: edit.revert()
            }
            for offset in [edit.anchor, edit.caret, edit.marked?.lowerBound ?? 0, edit.marked?.upperBound ?? 0] {
                XCTAssertEqual(edit.snapped(offset), offset)
            }
        }
    }

    func testDeletionAroundTheSelectionTrimsMarkedText() {
        var edit = LoomTextEdit("ab")
        edit.mark(with: "にほん")
        edit.place(3)
        edit.delete([1..<3, 3..<4])
        XCTAssertEqual(edit.text, "aん")
        XCTAssertEqual(edit.marked, 1..<2)
        XCTAssertEqual(edit.selection, 1..<1)
        edit.delete([0..<2])
        XCTAssertNil(edit.marked)
        XCTAssertEqual(edit.undoDepth, 1)
        edit.revert()
        XCTAssertEqual(edit.text, "ab")
    }

    func testFieldEditorSharesUndoAndKeepsCombiningMarksApart() {
        var field = LoomFieldEditor(text: "xb", sessionID: 1)
        _ = field.setSelection(utf16Start: 1, utf16End: 1, session: 1)
        _ = field.commitText("e", newCursorPosition: 1, session: 1)
        _ = field.commitText("\u{301}", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "xe\u{301}b")
        XCTAssertEqual(field.utf16Selection, LoomUTF16Range(start: 3, end: 3))
        _ = field.setComposingText("に", newCursorPosition: 1, session: 1)
        _ = field.setComposingText("にほん", newCursorPosition: 1, session: 1)
        _ = field.commitText("日本", newCursorPosition: 1, session: 1)
        XCTAssertEqual(field.text, "xe\u{301}日本b")
        XCTAssertTrue(field.revert().committed)
        XCTAssertEqual(field.text, "xe\u{301}b")
        XCTAssertEqual(field.utf16Selection, LoomUTF16Range(start: 3, end: 3))
    }

    func testReplacingAPartOfTheDraftKeepsTheLimitAndTheFilter() {
        var limited = LoomTextEdit("12", limit: 3)
        limited.mark(with: "abcd")
        XCTAssertTrue(limited.replace(2..<3, with: "x"))
        XCTAssertNil(limited.marked)
        XCTAssertEqual(limited.text, "12x")

        var digits = LoomTextEdit("")
        digits.allow = "[0-9]"
        digits.mark(with: "ab")
        XCTAssertTrue(digits.replace(0..<1, with: "1"))
        XCTAssertNil(digits.marked)
        XCTAssertEqual(digits.text, "1")

        var ended = LoomTextEdit("")
        ended.allow = "[0-9]"
        ended.mark(with: "ab")
        XCTAssertTrue(ended.replace(2..<2, with: ""))
        XCTAssertNil(ended.marked)
        XCTAssertEqual(ended.text, "")

        var whole = LoomTextEdit("12", limit: 4)
        whole.mark(with: "abcd")
        XCTAssertTrue(whole.replace(with: "xy"))
        XCTAssertEqual(whole.text, "12xy")
    }

    func testWordsKeepTheirUnderscoresApostrophesAndPoints() {
        let edit = LoomTextEdit("user_name don't 3.14 well-known a.b")
        XCTAssertEqual([0, 4, 13, 17, 23, 25, 27, 33].map(edit.word(at:)), [0..<9, 0..<9, 10..<15, 16..<20, 21..<25, 25..<26, 26..<31, 32..<35])
        func stops(from start: Int, forward: Bool) -> [Int] {
            var found: [Int] = [], at = start
            while true {
                let next = edit.word(from: at, forward: forward)
                if next == at { return found }
                found.append(next)
                at = next
            }
        }
        XCTAssertEqual(stops(from: 0, forward: true), [9, 15, 20, 25, 31, 35])
        XCTAssertEqual(stops(from: 35, forward: false), [32, 26, 21, 16, 10, 0])
    }

    func testAMarkThatDoesNotJoinAWordEndsIt() {
        XCTAssertEqual(LoomTextEdit("don\u{2019}t").word(at: 1), 0..<5)
        XCTAssertEqual(LoomTextEdit("1,234").word(at: 0), 0..<5)
        XCTAssertEqual(LoomTextEdit("1;2").word(at: 0), 0..<3)
        XCTAssertEqual(LoomTextEdit("a,b").word(at: 0), 0..<1)
        XCTAssertEqual(LoomTextEdit("a.1").word(at: 0), 0..<1)
        XCTAssertEqual(LoomTextEdit("end. Next").word(at: 0), 0..<3)
        XCTAssertEqual(LoomTextEdit("'quoted'").word(at: 3), 1..<7)
        XCTAssertEqual(LoomTextEdit("x..y").word(at: 0), 0..<1)
        for word in ["צה\"ל", "צה\u{5F4}ל", "ג'ירפה", "רח'", "רח\u{5F3}", "\u{661}\u{662}\u{66B}\u{663}", "\u{661}\u{66C}\u{662}\u{663}\u{664}", "co\u{AD}operate", "col\u{B7}legi"] {
            let edit = LoomTextEdit("\(word) x"), length = word.utf16.count
            XCTAssertEqual((0..<length).map(edit.word(at:)), Array(repeating: 0..<length, count: length), word)
            XCTAssertEqual(edit.word(from: 0, forward: true), length, word)
            XCTAssertEqual(edit.word(from: length, forward: false), 0, word)
        }
        XCTAssertEqual(LoomTextEdit("a\"b").word(at: 0), 0..<1)
        XCTAssertEqual(LoomTextEdit("\"של\"").word(at: 1), 1..<3)
        XCTAssertEqual(LoomTextEdit("a' b").word(at: 0), 0..<1)
        XCTAssertEqual(LoomTextEdit("\u{661}\u{66B} ").word(at: 0), 0..<1)
    }

    func testARunOfTypingOrDeletingIsOneUndoStep() {
        func steps(_ change: (inout LoomTextEdit) -> Void) -> [String] {
            var edit = LoomTextEdit("one two"), texts: [String] = []
            change(&edit)
            while edit.revertible {
                edit.revert()
                texts.append(edit.text)
            }
            return texts
        }
        func type(_ text: String, _ edit: inout LoomTextEdit) { for letter in text { edit.replace(with: String(letter), as: .typing) } }
        func erase(_ count: Int, _ edit: inout LoomTextEdit) { for _ in 0..<count { edit.replace(edit.before(edit.caret)..<edit.caret, with: "", as: .deleting) } }
        XCTAssertEqual(steps { type(" three", &$0) }, ["one two"])
        XCTAssertEqual(steps { $0.replace(with: "a"); $0.replace(with: "b") }, ["one twoa", "one two"])
        XCTAssertEqual(steps { type("ab", &$0); $0.place($0.caret); type("c", &$0) }, ["one twoab", "one two"])
        XCTAssertEqual(steps { type("ab", &$0); $0.select($0.caret..<$0.caret); type("c", &$0) }, ["one twoab", "one two"])
        XCTAssertEqual(steps { type("ab", &$0); $0.replace(0..<0, with: "c", as: .typing) }, ["one twoab", "one two"])
        XCTAssertEqual(steps { type("ab", &$0); $0.replace($0.caret - 1..<$0.caret, with: "c", as: .typing); type("d", &$0) }, ["one twoab", "one two"])
        XCTAssertEqual(steps { type("ab", &$0); $0.replace(with: "c"); type("d", &$0) }, ["one twoabc", "one twoab", "one two"])
        XCTAssertEqual(steps { type("ab", &$0); erase(3, &$0); type("c", &$0) }, ["one tw", "one twoab", "one two"])
        XCTAssertEqual(steps { $0.place(3); erase(2, &$0); $0.replace(1..<3, with: "", as: .deleting) }, ["one two"])
        XCTAssertEqual(steps { type("ab", &$0); $0.mark(with: "c"); $0.replace(with: "d"); type("e", &$0) }, ["one twoabd", "one twoab", "one two"])
        XCTAssertEqual(steps { type("ab", &$0); $0.revert(); $0.redo(); type("c", &$0) }, ["one twoab", "one two"])
        XCTAssertEqual(steps { type("ab", &$0); $0.reset("one twoab!"); $0.replace(9..<9, with: "c", as: .typing) }, ["one twoab!"])
        var editor = LoomFieldEditor(text: "one")
        type("a", &editor.edit)
        editor.beginBatchEdit()
        type("b", &editor.edit)
        editor.endBatchEdit()
        type("c", &editor.edit)
        XCTAssertEqual(steps { $0 = editor.edit }, ["oneab", "onea", "one"])
        editor = LoomFieldEditor(text: "one")
        type("a", &editor.edit)
        editor.beginBatchEdit()
        editor.edit.replace(3..<4, with: "b")
        editor.endBatchEdit()
        type("c", &editor.edit)
        XCTAssertEqual(steps { $0 = editor.edit }, ["oneb", "onea", "one"])
    }
}
