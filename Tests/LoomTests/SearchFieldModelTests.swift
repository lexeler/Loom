import Foundation
import LoomCore
import XCTest

final class SearchFieldModelTests: XCTestCase {
    private func layout(width: CGFloat = 300, height: CGFloat = 30, tokens: CGFloat = 0, left: Bool = false, bare: LoomSearchFieldLayout.BareInsets? = nil) -> LoomSearchFieldLayout {
        LoomSearchFieldLayout(size: CGSize(width: width, height: height), placeholderSize: CGSize(width: 45, height: 15), searchImageSize: CGSize(width: 12, height: 12),
                              clearSize: CGSize(width: 13, height: 13), tokensWidth: tokens, alignsLeft: left, bareInsets: bare)
    }

    func testIdlePromptIsCentredAndMovesToTheLeftEdge() {
        XCTAssertEqual(layout().holderFrame, CGRect(x: 115, y: 5, width: 70, height: 21))
        XCTAssertEqual(layout(left: true).holderFrame, CGRect(x: 10, y: 5, width: 70, height: 21))
        XCTAssertEqual(layout().iconFrame, CGRect(x: 4, y: 4, width: 12, height: 12))
        XCTAssertEqual(layout().placeholderFrame, CGRect(x: 25, y: 2, width: 45, height: 15))
    }

    func testTokensPushThePlaceholderAndEditorRight() {
        let plain = layout(left: true), tokens = layout(tokens: 40, left: true)
        XCTAssertEqual(plain.inputFrame, CGRect(x: 33, y: 7, width: 239, height: 21))
        XCTAssertEqual(tokens.inputFrame, CGRect(x: 73, y: 7, width: 239, height: 21))
        XCTAssertEqual(tokens.placeholderFrame.minX, plain.placeholderFrame.minX + 40)
        XCTAssertEqual(tokens.holderFrame.width, plain.holderFrame.width + 40)
        XCTAssertEqual(tokens.iconFrame, plain.iconFrame)
    }

    func testClearFrameLandsOnDevicePixels() {
        XCTAssertEqual(layout().clearFrame(scale: 2), CGRect(x: 277, y: 8.5, width: 13, height: 13))
        XCTAssertEqual(layout().clearFrame(scale: 1), CGRect(x: 277, y: 9, width: 13, height: 13))
        XCTAssertEqual(layout().spinnerFrame, CGRect(x: 274, y: 6, width: 18, height: 18))
    }

    func testBareFieldFillsItsInsetsAndClearsFromTheTrailingEdge() {
        let bare = layout(bare: .init(left: 28, right: 24))
        XCTAssertEqual(bare.inputFrame, CGRect(x: 26, y: 7, width: 250, height: 21))
        XCTAssertEqual(bare.clearZone(scale: 2), CGRect(x: 276, y: 0, width: 24, height: 30))
        XCTAssertEqual(layout(width: 20, bare: .init(left: 28, right: 24)).inputFrame.width, 0)
        XCTAssertEqual(layout().clearZone(scale: 2), CGRect(x: 273, y: 4.5, width: 21, height: 21))
    }

    func testClearAndSpinnerReplaceEachOther() {
        XCTAssertFalse(LoomSearchFieldModel().showsClear)
        XCTAssertTrue(LoomSearchFieldModel(state: .focus).showsClear)
        XCTAssertTrue(LoomSearchFieldModel(hasText: true).showsClear)
        XCTAssertFalse(LoomSearchFieldModel(state: .focus, isClearHidden: true).showsClear)
        let loading = LoomSearchFieldModel(state: .focus, hasText: true, isLoading: true)
        XCTAssertTrue(loading.showsSpinner)
        XCTAssertFalse(loading.showsClear)
        let unfocused = LoomSearchFieldModel(hasText: true, isLoading: true)
        XCTAssertFalse(unfocused.showsSpinner)
        XCTAssertTrue(unfocused.showsClear)
        let bare = LoomSearchFieldModel(state: .focus, isLoading: true, isBare: true)
        XCTAssertFalse(bare.showsSpinner)
        XCTAssertTrue(bare.showsClear)
    }

    func testCancellingEmptiesTheTextBeforeClosing() {
        XCTAssertEqual(LoomSearchFieldModel(state: .focus, hasText: true).cancellation, .clear)
        XCTAssertEqual(LoomSearchFieldModel(state: .focus).cancellation, .close)
        XCTAssertEqual(LoomSearchFieldModel(state: .focus, hasTokens: true).cancellation, .close)
        XCTAssertFalse(LoomSearchFieldModel(hasTokens: true).isEmpty)
        XCTAssertFalse(LoomSearchFieldModel(hasTokens: true).showsText)
    }

    func testReleaseFollowsThePressAndTheFocus() {
        let frames = layout(left: true), clear = CGPoint(x: 283, y: 15), text = CGPoint(x: 80, y: 15), outside = CGPoint(x: 80, y: 40)
        let focused = LoomSearchFieldModel(state: .focus, hasText: true)
        XCTAssertTrue(focused.pressesClear(at: clear, in: frames, scale: 2))
        XCTAssertFalse(focused.pressesClear(at: text, in: frames, scale: 2))
        XCTAssertFalse(LoomSearchFieldModel().pressesClear(at: clear, in: frames, scale: 2))
        func release(_ model: LoomSearchFieldModel, _ point: CGPoint, pressed: Bool = false, responder: Bool = true) -> LoomSearchFieldModel.Release {
            model.release(at: point, pressedClear: pressed, isResponder: responder, in: frames, scale: 2)
        }
        XCTAssertEqual(release(focused, clear, pressed: true), .cancel)
        XCTAssertEqual(release(focused, text, pressed: true), .ignore)
        XCTAssertEqual(release(focused, clear), .ignore)
        XCTAssertEqual(release(focused, text, responder: false), .refocus)
        XCTAssertEqual(release(focused, outside, pressed: true, responder: false), .ignore)
        XCTAssertEqual(release(LoomSearchFieldModel(), text, responder: false), .focus)
        let loading = LoomSearchFieldModel(state: .focus, hasText: true, isLoading: true)
        XCTAssertFalse(loading.pressesClear(at: clear, in: frames, scale: 2))
        XCTAssertEqual(release(loading, clear), .cancel)
    }

    func testOnlyALeadingBlankOrANewlineIsRejected() {
        func accepts(_ text: String?, at location: Int = 0, length: Int = 0, empty: Bool = true) -> Bool {
            LoomSearchFieldReplacement(text, range: NSRange(location: location, length: length), fieldIsEmpty: empty).isAccepted
        }
        XCTAssertFalse(accepts("\n"))
        for breaks in ["\n", "\r\n", "\n\n", "\u{2028}"] { XCTAssertFalse(accepts(breaks, at: 2, length: 3, empty: false)) }
        XCTAssertFalse(accepts(" "))
        XCTAssertFalse(accepts("\u{00a0}\t"))
        XCTAssertTrue(accepts(" ", empty: false))
        XCTAssertTrue(accepts(" ", at: 3, empty: false))
        XCTAssertTrue(accepts("", length: 4, empty: false))
        XCTAssertTrue(accepts("a\nb"))
        XCTAssertTrue(accepts("я"))
        XCTAssertTrue(accepts(nil))
    }

    func testSnapshotTrimsTheQueryAndDropsItWhenClosed() {
        XCTAssertEqual(LoomSearchFieldSnapshot.reported(state: .focus, text: " hi \n", responder: true), LoomSearchFieldSnapshot(state: .focus, query: "hi", responder: true))
        XCTAssertEqual(LoomSearchFieldSnapshot.reported(state: .none, text: "hi", responder: false), LoomSearchFieldSnapshot(state: .none, query: "", responder: false))
        XCTAssertEqual(LoomSearchFieldText.singleLine("\r\n hi \n"), " hi ")
    }

    func testBindingReportsEachEditOnceAndKeepsTypedSpaces() {
        var binding = LoomSearchFieldBinding()
        XCTAssertTrue(binding.edited("cat"))
        XCTAssertFalse(binding.edited("cat"))
        let echo = binding.received("cat", fieldText: "cat ", state: .focus, isResponder: true)
        XCTAssertFalse(echo.replaces || echo.closes)
        let typed = binding.received("dog", fieldText: "dog ", state: .focus, isResponder: true)
        XCTAssertFalse(typed.replaces || typed.closes)
        let replaced = binding.received("bird", fieldText: "dog", state: .focus, isResponder: false)
        XCTAssertTrue(replaced.replaces)
        XCTAssertFalse(replaced.closes)
        let emptied = binding.received("", fieldText: "bird", state: .focus, isResponder: false)
        XCTAssertTrue(emptied.replaces && emptied.closes)
        XCTAssertEqual(binding.text, "")
        XCTAssertTrue(binding.edited("fish"))
        let editing = binding.received("", fieldText: "fish", state: .focus, isResponder: true)
        XCTAssertTrue(editing.replaces)
        XCTAssertFalse(editing.closes)
    }

    func testCaretMovesExtendFromTheAnchorAndCollapseToTheEdge() {
        func move(_ location: Int, _ length: Int, anchor: Int? = nil, forward: Bool, extending: Bool) -> LoomSearchFieldCaretMove {
            LoomSearchFieldCaretMove(from: NSRange(location: location, length: length), anchor: anchor, forward: forward, extending: extending) { offset in
                let next = offset + (forward ? 1 : -1)
                return (0...5).contains(next) ? next : nil
            }
        }
        XCTAssertEqual(move(2, 0, forward: true, extending: false).selection, NSRange(location: 3, length: 0))
        XCTAssertEqual(move(1, 3, forward: true, extending: false).selection, NSRange(location: 4, length: 0))
        XCTAssertEqual(move(1, 3, forward: false, extending: false).selection, NSRange(location: 1, length: 0))
        XCTAssertNil(move(1, 3, forward: false, extending: false).anchor)
        let grown = move(2, 0, forward: false, extending: true)
        XCTAssertEqual(grown.selection, NSRange(location: 1, length: 1))
        XCTAssertEqual(grown.anchor, 2)
        XCTAssertEqual(grown.head, 1)
        let shrunk = move(1, 1, anchor: 2, forward: true, extending: true)
        XCTAssertEqual(shrunk.selection, NSRange(location: 2, length: 0))
        XCTAssertEqual(shrunk.anchor, 2)
        XCTAssertEqual(move(5, 0, forward: true, extending: true).selection, NSRange(location: 5, length: 0))
        XCTAssertEqual(move(0, 0, forward: false, extending: false).selection, NSRange(location: 0, length: 0))
    }
}
