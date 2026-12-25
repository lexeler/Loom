import Foundation
import LoomCore
import XCTest

final class TokenStepTests: XCTestCase {
    private func step(_ key: LoomTokenStep.Key?, _ selected: Int?, of count: Int, text: NSRange = NSRange(location: 0, length: 0), enabled: Bool = true,
                      removesAtStart: Bool = false) -> LoomTokenStep {
        LoomTokenStep(key, enabled: enabled, text: text, selected: selected, count: count, removesAtStart: removesAtStart)
    }

    func testArrowsWalkTheTokensAndReturnToTheText() {
        XCTAssertEqual(step(.left, nil, of: 3).action, .select(2))
        XCTAssertEqual(step(.left, 2, of: 3).action, .select(1))
        XCTAssertEqual(step(.left, 0, of: 3).action, .select(0))
        XCTAssertEqual(step(.left, nil, of: 0).action, .keep)
        XCTAssertEqual(step(.right, 1, of: 3).action, .select(2))
        XCTAssertEqual(step(.right, 2, of: 3).action, .edit)
        XCTAssertTrue(step(.left, nil, of: 0).handled && step(.right, 2, of: 3).handled)
        XCTAssertFalse(step(.right, nil, of: 3).handled)
        XCTAssertEqual(step(.right, nil, of: 3).action, .keep)
    }

    func testBackspaceSelectsTheLastTokenBeforeItRemovesOne() {
        XCTAssertEqual(step(.deleteBackward, nil, of: 2).action, .select(1))
        XCTAssertEqual(step(.deleteBackward, 1, of: 2).action, .remove(1))
        XCTAssertEqual(step(.deleteBackward, nil, of: 0, removesAtStart: true).action, .removeAtStart)
        XCTAssertTrue(step(.deleteBackward, nil, of: 0, removesAtStart: true).handled)
        XCTAssertFalse(step(.deleteBackward, nil, of: 0).handled)
        XCTAssertEqual(LoomTokenStep.afterRemoving(0, count: 2), .select(0))
        XCTAssertEqual(LoomTokenStep.afterRemoving(2, count: 2), .edit)
        XCTAssertEqual(LoomTokenStep.afterRemoving(3, count: 2), .select(1))
        XCTAssertEqual(LoomTokenStep.afterRemoving(1, count: 0), .edit)
    }

    func testTextUnderTheCaretComesFirst() {
        let selectedText = step(.deleteBackward, 1, of: 2, text: NSRange(location: 0, length: 3))
        XCTAssertEqual(selectedText.action, .select(nil))
        XCTAssertFalse(selectedText.handled)
        let inside = step(.left, 1, of: 2, text: NSRange(location: 2, length: 0))
        XCTAssertEqual(inside.action, .keep)
        XCTAssertFalse(inside.handled)
        XCTAssertFalse(step(nil, 1, of: 2).handled)
    }

    func testADisabledFieldAndReturnSwallowTheKey() {
        for key in [LoomTokenStep.Key.left, .right, .deleteBackward, nil] {
            let step = step(key, 0, of: 2, text: NSRange(location: 1, length: 1), enabled: false, removesAtStart: true)
            XCTAssertEqual(step.action, .keep)
            XCTAssertTrue(step.handled)
        }
        XCTAssertTrue(step(.insertNewline, nil, of: 0, text: NSRange(location: 4, length: 2)).handled)
        XCTAssertEqual(step(.insertNewline, nil, of: 0, text: NSRange(location: 4, length: 2)).action, .keep)
    }
}
