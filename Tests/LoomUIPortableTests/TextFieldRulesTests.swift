import Foundation
@testable import LoomUI
import XCTest

final class TextFieldRulesTests: XCTestCase {
    private func type(_ replacement: String, over range: NSRange, in text: String, allow pattern: String = "[0-9]*") -> LoomAllowRule.Change {
        var rule = LoomAllowRule()
        rule.pattern = pattern
        rule.willChange(text, in: range, marked: nil)
        return rule.didChange((text as NSString).replacingCharacters(in: range, with: replacement), isComposing: false)
    }

    func testTextThatDoesNotFitIsReplacedByWhatWasThere() {
        XCTAssertEqual(type("7", over: NSRange(location: 1, length: 0), in: "12"), .keep)
        XCTAssertEqual(type("ab", over: NSRange(location: 1, length: 0), in: "12"),
                       .restore("", replacing: NSRange(location: 1, length: 2), selection: NSRange(location: 1, length: 0)))
        XCTAssertEqual(type("abc", over: NSRange(location: 1, length: 2), in: "1234"),
                       .restore("23", replacing: NSRange(location: 1, length: 3), selection: NSRange(location: 1, length: 2)))
        XCTAssertEqual(type("", over: NSRange(location: 0, length: 2), in: "ab"), .keep)
        XCTAssertEqual(type("ab", over: NSRange(location: 0, length: 0), in: "", allow: ""), .keep)
    }

    func testRangesCountUTF16() {
        XCTAssertEqual(type("é", over: NSRange(location: 2, length: 0), in: "👍1"),
                       .restore("", replacing: NSRange(location: 2, length: 1), selection: NSRange(location: 2, length: 0)))
    }

    func testAChangeWithoutANoticeIsKept() {
        var rule = LoomAllowRule()
        rule.pattern = "[0-9]*"
        XCTAssertFalse(rule.isPending)
        XCTAssertEqual(rule.didChange("abc", isComposing: false), .keep)
    }

    func testComposedTextIsJudgedWhenTheCompositionEnds() {
        var rule = LoomAllowRule()
        rule.pattern = "[0-9]*"
        rule.willChange("12", in: NSRange(location: 2, length: 0), marked: nil)
        XCTAssertEqual(rule.didChange("12n", isComposing: true), .wait)
        rule.willChange("12n", in: NSRange(location: 2, length: 1), marked: NSRange(location: 2, length: 1))
        XCTAssertEqual(rule.didChange("12ni", isComposing: true), .wait)
        XCTAssertTrue(rule.isPending)
        XCTAssertEqual(rule.didChange("12に", isComposing: false),
                       .restore("", replacing: NSRange(location: 2, length: 1), selection: NSRange(location: 2, length: 0)))
        XCTAssertFalse(rule.isPending)
    }

    func testACompositionThatWasNotAnnouncedStartsFromTheTextWithoutIt() {
        var rule = LoomAllowRule()
        rule.pattern = "[0-9]*"
        rule.willChange("1n2", in: NSRange(location: 1, length: 1), marked: NSRange(location: 1, length: 1))
        XCTAssertEqual(rule.didChange("1abc2", isComposing: false),
                       .restore("", replacing: NSRange(location: 1, length: 3), selection: NSRange(location: 1, length: 0)))
    }

    func testAComposedAccentLeavesTheLetterBeforeIt() {
        var rule = LoomAllowRule()
        rule.pattern = "[0-9a-z]*"
        rule.willChange("12e\u{301}", in: NSRange(location: 3, length: 1), marked: NSRange(location: 3, length: 1))
        XCTAssertEqual(rule.didChange("12e7", isComposing: false), .keep)
        rule.willChange("12e\u{301}", in: NSRange(location: 3, length: 1), marked: NSRange(location: 3, length: 1))
        XCTAssertEqual(rule.didChange("12e!", isComposing: false),
                       .restore("", replacing: NSRange(location: 3, length: 1), selection: NSRange(location: 3, length: 0)))
    }

    func testAnInsertionRightAfterItsDeletionKeepsTheSelectedText() {
        var rule = LoomAllowRule()
        rule.pattern = "[0-9]*"
        rule.willChange("123", in: NSRange(location: 0, length: 2), marked: nil)
        rule.willChange("3", in: NSRange(location: 0, length: 0), marked: nil)
        XCTAssertEqual(rule.didChange("x3", isComposing: false),
                       .restore("12", replacing: NSRange(location: 0, length: 1), selection: NSRange(location: 0, length: 2)))
    }

    func testTheLineCountStaysBetweenOneAndTheLimit() {
        func lines(_ height: CGFloat, _ lineHeight: CGFloat = 16, limit: Int = 4) -> Int {
            LoomFieldLines.count(filling: height, lineHeight: lineHeight, limit: limit)
        }
        XCTAssertEqual(lines(0), 1)
        XCTAssertEqual(lines(32), 2)
        XCTAssertEqual(lines(33), 2)
        XCTAssertEqual(lines(160), 4)
        XCTAssertEqual(lines(48, limit: 0), 1)
        XCTAssertEqual(lines(3, 0), 3)
    }
}
