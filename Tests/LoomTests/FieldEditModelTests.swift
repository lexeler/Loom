import XCTest
import LoomCore

final class FieldEditModelTests: XCTestCase {
    func testUTF16RoundTripAndBoundaries() {
        let editor = LoomFieldEditor(text: "a😀b👨‍👩‍👧‍👦e\u{0301}你")
        XCTAssertEqual(editor.text.count, 6)
        XCTAssertEqual(editor.utf16Count, 1 + 2 + 1 + 11 + 2 + 1)

        let expectedUTF16 = [0, 1, 3, 4, 15, 17, 18]
        for (charIndex, utf16) in expectedUTF16.enumerated() {
            XCTAssertEqual(editor.utf16Offset(forCharacter: charIndex), utf16)
            XCTAssertEqual(editor.characterIndex(forUTF16: utf16, rounding: .down), charIndex)
            XCTAssertEqual(editor.characterIndex(forUTF16: utf16, rounding: .up), charIndex)
        }

        XCTAssertEqual(editor.characterIndex(forUTF16: 2, rounding: .down), 1)
        XCTAssertEqual(editor.characterIndex(forUTF16: 2, rounding: .up), 2)

        XCTAssertEqual(editor.characterIndex(forUTF16: 7, rounding: .down), 3)
        XCTAssertEqual(editor.characterIndex(forUTF16: 7, rounding: .up), 4)

        XCTAssertEqual(editor.characterIndex(forUTF16: 16, rounding: .down), 4)
        XCTAssertEqual(editor.characterIndex(forUTF16: 16, rounding: .up), 5)

        XCTAssertEqual(editor.characterIndex(forUTF16: -100, rounding: .down), 0)
        XCTAssertEqual(editor.characterIndex(forUTF16: 999, rounding: .up), 6)
    }

    func testBoundsClampingOnRangesAndQueries() {
        var editor = LoomFieldEditor(text: "hi😀", sessionID: 1)
        _ = editor.setSelection(utf16Start: -50, utf16End: 500, session: 1)
        XCTAssertEqual(editor.selection, 0..<3)
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 0, end: 4))

        _ = editor.setSelection(utf16Start: 3, utf16End: 3, session: 1)
        XCTAssertEqual(editor.selection, 2..<2)
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 2, end: 2))

        _ = editor.setSelection(utf16Start: 4, utf16End: 1, session: 1)
        XCTAssertEqual(editor.selection, 1..<3)
        XCTAssertEqual(editor.selectedText, "i😀")

        _ = editor.setComposingRegion(utf16Start: 3, utf16End: -4, session: 1)
        XCTAssertEqual(editor.marked, 0..<3)

        let negativeDelete = editor.deleteSurroundingText(beforeUTF16: -1, afterUTF16: 0, session: 1)
        XCTAssertTrue(negativeDelete.rejected)
        XCTAssertEqual(editor.text, "hi😀")

        let negativeCodePointDelete = editor.deleteSurroundingTextInCodePoints(beforeCodePoints: 0, afterCodePoints: -2, session: 1)
        XCTAssertTrue(negativeCodePointDelete.rejected)
        XCTAssertEqual(editor.text, "hi😀")

        XCTAssertEqual(editor.textBeforeCursor(maxUTF16: -5), "")
        XCTAssertEqual(editor.textAfterCursor(maxUTF16: -5), "")
    }

    func testLatinAutocorrectionSingleFinalCommit() {
        var editor = LoomFieldEditor(sessionID: 1)
        for step in ["t", "te", "teh"] {
            let result = editor.setComposingText(step, newCursorPosition: 1, session: 1)
            XCTAssertFalse(result.committed)
            XCTAssertEqual(editor.markedText, step)
        }
        XCTAssertEqual(editor.commitCount, 0)

        XCTAssertTrue(editor.beginBatchEdit(session: 1))
        let replace = editor.commitText("the", newCursorPosition: 1, session: 1)
        XCTAssertFalse(replace.committed)
        let space = editor.commitText(" ", newCursorPosition: 1, session: 1)
        XCTAssertFalse(space.committed)
        let end = editor.endBatchEdit(session: 1)
        XCTAssertTrue(end.committed)

        XCTAssertEqual(editor.text, "the ")
        XCTAssertNil(editor.marked)
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 4, end: 4))
        XCTAssertEqual(editor.commitCount, 1)
    }

    func testCJKCompositionAndFinish() {
        var editor = LoomFieldEditor(sessionID: 2)
        for prefix in ["n", "ni", "nih", "niha", "nihao"] {
            let result = editor.setComposingText(prefix, newCursorPosition: 1, session: 2)
            XCTAssertFalse(result.committed)
            XCTAssertEqual(editor.text, prefix)
            XCTAssertEqual(editor.utf16Marked, LoomUTF16Range(start: 0, end: prefix.utf16.count))
        }
        XCTAssertEqual(editor.commitCount, 0)

        let commit = editor.commitText("你好", newCursorPosition: 1, session: 2)
        XCTAssertTrue(commit.committed)
        XCTAssertEqual(editor.text, "你好")
        XCTAssertNil(editor.marked)
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 2, end: 2))
        XCTAssertEqual(editor.commitCount, 1)

        _ = editor.setComposingText("世界", newCursorPosition: 1, session: 2)
        XCTAssertEqual(editor.text, "你好世界")
        XCTAssertEqual(editor.utf16Marked, LoomUTF16Range(start: 2, end: 4))
        let finished = editor.finishComposingText(session: 2)
        XCTAssertTrue(finished.committed)
        XCTAssertNil(editor.marked)
        XCTAssertEqual(editor.commitCount, 2)
    }

    func testEmptyComposingRegionCommitsDraftOnce() {
        var editor = LoomFieldEditor(sessionID: 1)
        XCTAssertFalse(editor.setComposingText("に", newCursorPosition: 1, session: 1).committed)
        XCTAssertTrue(editor.setComposingRegion(utf16Start: 1, utf16End: 1, session: 2).rejected)
        XCTAssertEqual(editor.markedText, "に")
        XCTAssertTrue(editor.setComposingRegion(utf16Start: 1, utf16End: 1, session: 1).committed)
        XCTAssertEqual(editor.text, "に")
        XCTAssertNil(editor.marked)
        XCTAssertFalse(editor.finishComposingText(session: 1).committed)
        XCTAssertFalse(editor.endSession().committed)
        XCTAssertEqual(editor.commitCount, 1)
    }

    func testEmptyComposingTextCommitsDeletionOfSelectedOrMarkedText() {
        for composing in [false, true] {
            var editor = LoomFieldEditor(text: "a😀b", sessionID: 1)
            editor.setSelection(utf16Start: 1, utf16End: 3, session: 1)
            if composing { editor.setComposingText("に", newCursorPosition: 1, session: 1) }
            XCTAssertTrue(editor.setComposingText("", newCursorPosition: 1, session: 1).committed)
            XCTAssertEqual(editor.text, "ab")
            XCTAssertNil(editor.marked)
            XCTAssertFalse(editor.finishComposingText(session: 1).committed)
            XCTAssertEqual(editor.commitCount, 1)
            editor.revert()
            XCTAssertEqual(editor.text, "a😀b")
        }
    }

    func testEmptyComposingRegionDefersCommitUntilBatchEnds() {
        var editor = LoomFieldEditor(text: "a", limit: 2)
        editor.beginBatchEdit()
        editor.setComposingText("ni", newCursorPosition: 1)
        XCTAssertFalse(editor.setComposingRegion(utf16Start: 3, utf16End: 3).committed)
        XCTAssertEqual(editor.text, "an")
        XCTAssertFalse(editor.finishComposingText().committed)
        XCTAssertTrue(editor.endBatchEdit().committed)
        XCTAssertEqual(editor.commitCount, 1)
    }

    func testBatchDoesNotPublishTheNextDraft() {
        var editor = LoomFieldEditor(limit: 1)
        editor.beginBatchEdit()
        editor.beginBatchEdit()
        editor.setComposingText("a", newCursorPosition: 1)
        XCTAssertFalse(editor.setComposingRegion(utf16Start: 1, utf16End: 1).committed)
        editor.setComposingText("bad", newCursorPosition: 1)
        XCTAssertFalse(editor.endBatchEdit().committed)
        XCTAssertFalse(editor.endBatchEdit().committed)
        XCTAssertEqual(editor.markedText, "bad")
        XCTAssertEqual(editor.commitCount, 0)
        XCTAssertFalse(editor.reset(text: editor.text).anyChange)
        XCTAssertTrue(editor.setComposingText("", newCursorPosition: 1).committed)
        XCTAssertEqual(editor.text, "a")
        XCTAssertFalse(editor.endSession().committed)
        XCTAssertEqual(editor.commitCount, 1)
    }

    func testExternalResetDiscardsDeferredBatchCommit() {
        var editor = LoomFieldEditor()
        editor.beginBatchEdit()
        editor.commitText("a", newCursorPosition: 1)
        editor.setComposingText("draft", newCursorPosition: 1)
        XCTAssertFalse(editor.endBatchEdit().committed)
        XCTAssertTrue(editor.reset(text: "external").textChanged)
        XCTAssertFalse(editor.endSession().committed)
        XCTAssertEqual(editor.commitCount, 0)
    }

    func testMovingTheComposingRegionDoesNotCommitRejectedInput() {
        for limit in [0, 1] {
            var editor = LoomFieldEditor(limit: limit)
            editor.edit.allow = "[0-9]"
            editor.setComposingText("xx", newCursorPosition: 1)
            XCTAssertFalse(editor.setComposingRegion(utf16Start: 1, utf16End: 2).committed)
            XCTAssertFalse(editor.setComposingText("", newCursorPosition: 1).committed)
            XCTAssertEqual(editor.text, "")
            XCTAssertNil(editor.marked)
            XCTAssertEqual(editor.commitCount, 0)
        }
    }

    func testMovingTheComposingRegionBeforeRejectedDraftReplacesCommittedText() {
        var editor = LoomFieldEditor(text: "12", limit: 2, sessionID: 1)
        editor.edit.allow = "[0-9]"
        XCTAssertFalse(editor.setComposingText("x", newCursorPosition: 1, session: 1).committed)
        XCTAssertEqual(editor.text, "12x")

        XCTAssertFalse(editor.setComposingRegion(utf16Start: 0, utf16End: 2, session: 1).committed)
        XCTAssertEqual(editor.text, "12")
        XCTAssertEqual(editor.markedText, "12")
        XCTAssertEqual(editor.commitCount, 0)
        XCTAssertEqual(editor.edit.undoDepth, 0)

        XCTAssertTrue(editor.commitText("3", newCursorPosition: 1, session: 1).committed)
        XCTAssertEqual(editor.text, "3")
        XCTAssertNil(editor.marked)
        XCTAssertEqual(editor.commitCount, 1)
        XCTAssertEqual(editor.edit.undoDepth, 1)
        editor.revert()
        XCTAssertEqual(editor.text, "12")
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 2, end: 2))
    }

    func testMovingTheComposingRegionAfterRejectedDraftTracksUTF16Suffix() {
        for (start, end, draft) in [(1, 1, "💡x"), (3, 1, "x")] {
            var editor = LoomFieldEditor(text: "1😀23", limit: 4, sessionID: 1)
            editor.edit.allow = "[0-9]"
            editor.setSelection(utf16Start: start, utf16End: end, session: 1)
            editor.setComposingText(draft, newCursorPosition: 1, session: 1)
            let suffix = editor.utf16Count - 2

            XCTAssertFalse(editor.setComposingRegion(utf16Start: suffix, utf16End: suffix + 2, session: 1).committed)
            XCTAssertEqual(editor.text, "1😀23")
            XCTAssertEqual(editor.utf16Marked, LoomUTF16Range(start: 3, end: 5))
            XCTAssertEqual(editor.edit.anchor, start)
            XCTAssertEqual(editor.edit.caret, end)

            XCTAssertTrue(editor.commitText("4", newCursorPosition: 1, session: 1).committed)
            XCTAssertEqual(editor.text, "1😀4")
            XCTAssertEqual(editor.edit.undoDepth, 1)
            editor.revert()
            XCTAssertEqual(editor.text, "1😀23")
            XCTAssertEqual(editor.edit.anchor, start)
            XCTAssertEqual(editor.edit.caret, end)
        }
    }

    func testMovingTheComposingRegionAfterExpandingRejectedDraftKeepsThePrefix() {
        var editor = LoomFieldEditor(text: "12", limit: 2, sessionID: 1)
        editor.edit.allow = "[0-9]"
        editor.setComposingText("x", newCursorPosition: 1, session: 1)

        XCTAssertFalse(editor.setComposingRegion(utf16Start: 1, utf16End: 3, session: 1).committed)
        XCTAssertEqual(editor.markedText, "2x")
        XCTAssertFalse(editor.setComposingRegion(utf16Start: 0, utf16End: 1, session: 1).committed)
        XCTAssertEqual(editor.text, "12")
        XCTAssertEqual(editor.markedText, "1")

        XCTAssertTrue(editor.commitText("3", newCursorPosition: 1, session: 1).committed)
        XCTAssertEqual(editor.text, "32")
        XCTAssertEqual(editor.edit.undoDepth, 1)
        editor.revert()
        XCTAssertEqual(editor.text, "12")
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 2, end: 2))
    }

    func testMovingTheComposingRegionAfterExpandingRejectedDraftTracksUTF16Suffix() {
        var editor = LoomFieldEditor(text: "1😀243", limit: 5, sessionID: 1)
        editor.edit.allow = "[0-9]"
        editor.setSelection(utf16Start: 1, utf16End: 3, session: 1)
        editor.setComposingText("x", newCursorPosition: 1, session: 1)
        XCTAssertEqual(editor.text, "1x243")

        XCTAssertFalse(editor.setComposingRegion(utf16Start: 0, utf16End: 4, session: 1).committed)
        XCTAssertEqual(editor.markedText, "1x24")
        XCTAssertFalse(editor.setComposingRegion(utf16Start: 4, utf16End: 5, session: 1).committed)
        XCTAssertEqual(editor.text, "1😀243")
        XCTAssertEqual(editor.utf16Marked, LoomUTF16Range(start: 5, end: 6))

        XCTAssertTrue(editor.commitText("5", newCursorPosition: 1, session: 1).committed)
        XCTAssertEqual(editor.text, "1😀245")
        editor.revert()
        XCTAssertEqual(editor.text, "1😀243")
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 1, end: 3))
    }

    func testMovingTheComposingRegionOverPartOfRejectedDraftRestoresSelection() {
        var editor = LoomFieldEditor(text: "1234", sessionID: 1)
        editor.edit.allow = "[0-9]"
        editor.setSelection(utf16Start: 3, utf16End: 1, session: 1)
        editor.setComposingText("xx", newCursorPosition: 1, session: 1)
        XCTAssertEqual(editor.text, "1xx4")

        XCTAssertFalse(editor.setComposingRegion(utf16Start: 2, utf16End: 4, session: 1).committed)
        XCTAssertEqual(editor.text, "1234")
        XCTAssertNil(editor.marked)
        XCTAssertEqual(editor.edit.anchor, 3)
        XCTAssertEqual(editor.edit.caret, 1)
        XCTAssertEqual(editor.edit.undoDepth, 0)
    }

    func testMovingTheComposingRegionDoesNotSplitRestoredFlag() {
        var editor = LoomFieldEditor(text: "1🇧🇷3", sessionID: 1)
        editor.edit.allow = "[0-9]"
        editor.setSelection(utf16Start: 0, utf16End: 1, session: 1)
        editor.setComposingText("🇦", newCursorPosition: 1, session: 1)
        XCTAssertEqual(editor.text, "🇦🇧🇷3")

        XCTAssertFalse(editor.setComposingRegion(utf16Start: 4, utf16End: 6, session: 1).committed)
        XCTAssertEqual(editor.text, "1🇧🇷3")
        XCTAssertNil(editor.marked)
        XCTAssertEqual(editor.selectedText, "1")
    }

    func testMovingTheComposingRegionAfterSurroundingDeletionRestoresSelection() {
        var editor = LoomFieldEditor(text: "12333", limit: 5, sessionID: 1)
        editor.edit.allow = "[0-9]"
        editor.setSelection(utf16Start: 2, utf16End: 2, session: 1)
        editor.setComposingText("x", newCursorPosition: 1, session: 1)
        editor.setSelection(utf16Start: 6, utf16End: 6, session: 1)
        editor.deleteSurroundingText(beforeUTF16: 1, afterUTF16: 0, session: 1)
        XCTAssertEqual(editor.text, "12x33")

        XCTAssertFalse(editor.setComposingRegion(utf16Start: 3, utf16End: 4, session: 1).committed)
        XCTAssertEqual(editor.text, "12333")
        XCTAssertNil(editor.marked)
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 2, end: 2))
        XCTAssertEqual(editor.edit.undoDepth, 0)
    }

    func testEmojiDeletionPreservesValidGraphemes() {
        var editor = LoomFieldEditor(text: "Hi 👋🏽👨‍👩‍👧‍👦😀", sessionID: 3)
        XCTAssertEqual(editor.text.count, 6)

        _ = editor.deleteSurroundingText(beforeUTF16: 1, afterUTF16: 0, session: 3)
        XCTAssertEqual(editor.text, "Hi 👋🏽👨‍👩‍👧‍👦")
        XCTAssertEqual(editor.selection, 5..<5)

        _ = editor.deleteSurroundingText(beforeUTF16: 1, afterUTF16: 0, session: 3)
        XCTAssertEqual(editor.text, "Hi 👋🏽")
        XCTAssertEqual(editor.selection, 4..<4)

        _ = editor.deleteSurroundingTextInCodePoints(beforeCodePoints: 1, afterCodePoints: 0, session: 3)
        XCTAssertEqual(editor.text, "Hi ")
        XCTAssertEqual(editor.selection, 3..<3)

        _ = editor.setSelection(utf16Start: 0, utf16End: 0, session: 3)
        _ = editor.commitText("😀", newCursorPosition: 0, session: 3)
        XCTAssertEqual(editor.text, "😀Hi ")
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 0, end: 0))

        _ = editor.deleteSurroundingText(beforeUTF16: 0, afterUTF16: 1, session: 3)
        XCTAssertEqual(editor.text, "Hi ")
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 0, end: 0))
    }

    func testSurroundingDeletionKeepsComposingText() {
        var editor = LoomFieldEditor(text: "hello ", sessionID: 8)
        _ = editor.setComposingText("wor", newCursorPosition: 1, session: 8)

        _ = editor.deleteSurroundingText(beforeUTF16: 1, afterUTF16: 0, session: 8)
        XCTAssertEqual(editor.text, "hellowor")
        XCTAssertEqual(editor.markedText, "wor")

        _ = editor.deleteSurroundingTextInCodePoints(beforeCodePoints: 1, afterCodePoints: 0, session: 8)
        XCTAssertEqual(editor.text, "hellwor")
        XCTAssertEqual(editor.markedText, "wor")

        _ = editor.setSelection(utf16Start: 5, utf16End: 5, session: 8)
        _ = editor.deleteSurroundingText(beforeUTF16: 1, afterUTF16: 0, session: 8)
        XCTAssertEqual(editor.text, "helwor")
        XCTAssertEqual(editor.markedText, "wor")
    }

    func testReplacementLimitAndMultiline() {
        var single = LoomFieldEditor(text: "hello world", multiline: false, limit: 12, sessionID: 4)
        _ = single.replaceText(utf16Start: 6, utf16End: 11, text: "loom\nandroid", newCursorPosition: 1, session: 4)
        XCTAssertEqual(single.text, "hello looman")
        XCTAssertEqual(single.text.count, 12)
        XCTAssertEqual(single.utf16Selection, LoomUTF16Range(start: 12, end: 12))

        var multi = LoomFieldEditor(text: "line1", multiline: true, limit: 0, sessionID: 5)
        _ = multi.commitText("\r\nline2", newCursorPosition: 1, session: 5)
        XCTAssertEqual(multi.text, "line1\nline2")
        XCTAssertEqual(multi.utf16Selection, LoomUTF16Range(start: 11, end: 11))
    }

    func testFilteredIMEInputPreservesSelectionUntilExplicitDeletion() {
        var editor = LoomFieldEditor(text: "hello world", sessionID: 1)
        editor.setSelection(utf16Start: 11, utf16End: 6, session: 1)
        let before = editor

        XCTAssertEqual(editor.commitText("\r\n", newCursorPosition: 0, session: 1), LoomFieldEditResult())
        XCTAssertEqual(editor.replaceText(utf16Start: 6, utf16End: 11, text: "\r\n", newCursorPosition: 0, session: 1), LoomFieldEditResult())
        XCTAssertEqual(editor, before)

        editor.replaceText(utf16Start: 6, utf16End: 11, text: "", newCursorPosition: 1, session: 1)
        XCTAssertEqual(editor.text, "hello ")
        XCTAssertEqual(editor.edit.caret, 6)
        XCTAssertEqual(editor.edit.undoDepth, 1)
        editor.revert()
        XCTAssertEqual(editor.text, before.text)
        XCTAssertEqual(editor.edit.anchor, 11)
        XCTAssertEqual(editor.edit.caret, 6)
    }

    func testFilteredIMEInputKeepsPreeditUntilExplicitEmptyCommit() {
        var editor = LoomFieldEditor(text: "abc", sessionID: 1)
        editor.setComposingRegion(utf16Start: 1, utf16End: 2, session: 1)
        let before = editor

        XCTAssertEqual(editor.setComposingText("\r\n", newCursorPosition: 0, session: 1), LoomFieldEditResult())
        XCTAssertEqual(editor.commitText("\r\n", newCursorPosition: 0, session: 1), LoomFieldEditResult())
        XCTAssertEqual(editor.replaceText(utf16Start: 1, utf16End: 2, text: "\r\n", newCursorPosition: 0, session: 1), LoomFieldEditResult())
        XCTAssertEqual(editor, before)

        XCTAssertTrue(editor.commitText("", newCursorPosition: 1, session: 1).committed)
        XCTAssertEqual(editor.text, "ac")
        XCTAssertNil(editor.marked)
        editor.revert()
        XCTAssertEqual(editor.text, before.text)
    }

    func testSurroundingTextQueriesDoNotSplitSurrogates() {
        var editor = LoomFieldEditor(text: "a😀b😀c", sessionID: 6)
        _ = editor.setSelection(utf16Start: 3, utf16End: 4, session: 6)
        XCTAssertEqual(editor.selectedText, "b")
        XCTAssertEqual(editor.textBeforeCursor(maxUTF16: 1), "")
        XCTAssertEqual(editor.textBeforeCursor(maxUTF16: 2), "😀")
        XCTAssertEqual(editor.textBeforeCursor(maxUTF16: 3), "a😀")
        XCTAssertEqual(editor.textAfterCursor(maxUTF16: 1), "")
        XCTAssertEqual(editor.textAfterCursor(maxUTF16: 2), "😀")
        XCTAssertEqual(editor.textAfterCursor(maxUTF16: 3), "😀c")
    }

    func testStaleCallbacksRejectedAcrossFiftyFocusSwaps() {
        var first = LoomFieldEditor(sessionID: 1)
        var second = LoomFieldEditor(sessionID: 0)
        var nextSession: UInt64 = 1

        for step in 0..<50 {
            let staleSession = nextSession
            nextSession += 1
            if step % 2 == 0 {
                _ = first.setComposingText("draft\(step)", newCursorPosition: 1, session: staleSession)
                _ = first.endSession()
                second.beginSession(nextSession)

                let staleCommit = second.commitText("leaked", newCursorPosition: 1, session: staleSession)
                XCTAssertTrue(staleCommit.rejected)
                let staleCompose = second.setComposingText("leaked", newCursorPosition: 1, session: staleSession)
                XCTAssertTrue(staleCompose.rejected)
                let staleDelete = second.deleteSurroundingText(beforeUTF16: 1, afterUTF16: 0, session: staleSession)
                XCTAssertTrue(staleDelete.rejected)
                let staleSelect = second.setSelection(utf16Start: 0, utf16End: 1, session: staleSession)
                XCTAssertTrue(staleSelect.rejected)
                XCTAssertEqual(second.text, "")
                XCTAssertEqual(second.utf16Selection, LoomUTF16Range(start: 0, end: 0))
            } else {
                _ = second.endSession()
                first.beginSession(nextSession)

                let staleCommit = first.commitText("leaked", newCursorPosition: 1, session: staleSession)
                XCTAssertTrue(staleCommit.rejected)
                XCTAssertNil(first.marked)
                XCTAssertTrue(first.caret >= 0 && first.caret <= first.text.count)
            }
        }
        XCTAssertEqual(second.text, "")
        XCTAssertEqual(second.commitCount, 0)
    }

    func testIMETraceComposingRegionReplacementAndUndo() {
        var editor = LoomFieldEditor(text: "helLo wrld", multiline: true, sessionID: 10)
        _ = editor.setComposingRegion(utf16Start: 6, utf16End: 10, session: 10)
        XCTAssertEqual(editor.markedText, "wrld")
        XCTAssertEqual(editor.commitCount, 0)

        let composed = editor.setComposingText("worl", newCursorPosition: 1, session: 10)
        XCTAssertFalse(composed.committed)
        XCTAssertEqual(editor.text, "helLo worl")
        XCTAssertEqual(editor.utf16Marked, LoomUTF16Range(start: 6, end: 10))
        XCTAssertEqual(editor.commitCount, 0)

        let committed = editor.commitText("world!", newCursorPosition: 1, session: 10)
        XCTAssertTrue(committed.committed)
        XCTAssertEqual(editor.text, "helLo world!")
        XCTAssertNil(editor.marked)
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 12, end: 12))
        XCTAssertEqual(editor.commitCount, 1)

        _ = editor.setSelection(utf16Start: 3, utf16End: 4, session: 10)
        XCTAssertEqual(editor.selectedText, "L")
        _ = editor.commitText("l", newCursorPosition: 1, session: 10)
        XCTAssertEqual(editor.text, "hello world!")
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 4, end: 4))
        XCTAssertEqual(editor.commitCount, 2)

        _ = editor.revert()
        XCTAssertEqual(editor.text, "helLo world!")
    }

    func testIMETraceMultilineCJKAndEmojiFlags() {
        var editor = LoomFieldEditor(multiline: true, sessionID: 11)
        _ = editor.setComposingText("zhong", newCursorPosition: 1, session: 11)
        _ = editor.setComposingText("zhongguo", newCursorPosition: 1, session: 11)
        XCTAssertEqual(editor.commitCount, 0)
        _ = editor.commitText("中国", newCursorPosition: 1, session: 11)
        XCTAssertEqual(editor.commitCount, 1)

        _ = editor.commitText("\n🇺🇳👍🏽", newCursorPosition: 1, session: 11)
        XCTAssertEqual(editor.text, "中国\n🇺🇳👍🏽")
        XCTAssertEqual(editor.text.count, 5)
        XCTAssertEqual(editor.utf16Count, 2 + 1 + 4 + 4)

        _ = editor.deleteSurroundingText(beforeUTF16: 1, afterUTF16: 0, session: 11)
        XCTAssertEqual(editor.text, "中国\n🇺🇳")
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 7, end: 7))

        _ = editor.deleteSurroundingText(beforeUTF16: 1, afterUTF16: 0, session: 11)
        XCTAssertEqual(editor.text, "中国\n")
        XCTAssertEqual(editor.utf16Selection, LoomUTF16Range(start: 3, end: 3))
    }
}
