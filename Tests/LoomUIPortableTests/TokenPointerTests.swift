import LoomCore
import Foundation
@testable import LoomUI
import XCTest

private final class StubToken {
    let frame: CGRect

    init(x: CGFloat, y: CGFloat = 4, width: CGFloat = 60) { frame = CGRect(x: x, y: y, width: width, height: 22) }

    var clear: CGRect { CGRect(x: frame.width - 21, y: 4, width: 13, height: 13) }
}

final class TokenPointerTests: XCTestCase {
    private let first = StubToken(x: 5), second = StubToken(x: 70)

    private func hit(_ x: CGFloat, _ y: CGFloat = 15, in tokens: [StubToken]? = nil) -> LoomTokenHit<StubToken>? {
        LoomTokenHit(at: CGPoint(x: x, y: y), in: tokens ?? [first, second], frame: \.frame, clear: \.clear)
    }

    private func click(from down: LoomTokenHit<StubToken>?, to up: LoomTokenHit<StubToken>?) -> LoomTokenPress<StubToken>.Click? {
        var press = LoomTokenPress<StubToken>()
        _ = press.press(down, enabled: true, placeholder: false)
        return press.release(up, enabled: true)
    }

    func testAHitNamesTheTokenAndItsClearButton() throws {
        XCTAssertTrue(try XCTUnwrap(hit(10)).token === first)
        XCTAssertFalse(try XCTUnwrap(hit(10)).onClear)
        XCTAssertTrue(try XCTUnwrap(hit(50)).onClear)
        XCTAssertTrue(try XCTUnwrap(hit(115)).token === second)
        XCTAssertTrue(try XCTUnwrap(hit(115)).onClear, "the button is measured from its own token")
        XCTAssertNil(hit(67), "the gap between tokens is empty")
        XCTAssertNil(hit(10, 27))
    }

    func testAValueHostHitsOnlyActiveTokensAndUsesAbsoluteClearFrames() throws {
        let frame = CGRect(x: 10, y: 4, width: 60, height: 22), at = CGPoint(x: 20, y: 15)
        func hit(_ active: (Int) -> Bool) -> LoomTokenHit<Int>? {
            LoomTokenHit(at: at, in: [1, 2], frame: { _ in frame }, clear: { CGRect(x: $0 == 1 ? 14 : 49, y: 8, width: 13, height: 13) }, clearIsLocal: false, active: active)
        }
        XCTAssertEqual(hit { _ in true }?.token, 2); XCTAssertFalse(try XCTUnwrap(hit { _ in true }).onClear)
        XCTAssertEqual(hit { $0 == 1 }?.token, 1); XCTAssertTrue(try XCTUnwrap(hit { $0 == 1 }).onClear)
        XCTAssertNil(hit { _ in false })
    }

    func testTheTopmostOfTwoTokensThatCrossWhileTheyMoveIsHit() throws {
        let over = StubToken(x: 30)
        XCTAssertTrue(try XCTUnwrap(hit(40, in: [first, over])).token === over)
        XCTAssertTrue(try XCTUnwrap(hit(20, in: [first, over])).token === first)
    }

    func testAClickRemovesOnlyWhenItStartsAndEndsOnTheClearButton() {
        guard case let .remove(token)? = click(from: hit(50), to: hit(52)) else { return XCTFail("the token stays") }
        XCTAssertTrue(token === first)
        for (down, up) in [(10, 50), (50, 10), (10, 12)] as [(CGFloat, CGFloat)] {
            guard case let .select(token)? = click(from: hit(down), to: hit(up)) else { return XCTFail("\(down) to \(up) selects") }
            XCTAssertTrue(token === first)
        }
    }

    func testAClickThatLeavesItsTokenDoesNothing() {
        XCTAssertNil(click(from: hit(10), to: hit(80)))
        XCTAssertNil(click(from: hit(10), to: nil))
        XCTAssertNil(click(from: nil, to: hit(10)))
        let replaced = StubToken(x: 5)
        XCTAssertNil(click(from: hit(10), to: hit(10, in: [replaced])), "a token that took the place of the pressed one is another token")
    }

    func testAPressBesideTheTokensFocusesOnThePlaceholderOnly() {
        var press = LoomTokenPress<StubToken>()
        XCTAssertTrue(press.press(nil, enabled: true, placeholder: true))
        XCTAssertFalse(press.press(nil, enabled: true, placeholder: false))
        XCTAssertFalse(press.press(hit(10), enabled: true, placeholder: true))
        XCTAssertFalse(press.press(nil, enabled: false, placeholder: true))
    }

    func testADisabledFieldAndACancelledPressIgnoreTheRelease() {
        var press = LoomTokenPress<StubToken>()
        _ = press.press(hit(10), enabled: true, placeholder: false)
        XCTAssertNil(press.release(hit(10), enabled: false))
        XCTAssertNil(press.release(hit(10), enabled: true), "a press is released once")
        _ = press.press(hit(10), enabled: true, placeholder: false)
        press.cancel()
        XCTAssertNil(press.release(hit(10), enabled: true))
    }

    private func scroll(content: CGFloat = 186) -> LoomTokenScroll {
        var scroll = LoomTokenScroll(size: CGSize(width: 340, height: 108))
        scroll.content = content
        return scroll
    }

    func testTheOffsetStaysInsideTheTokens() {
        var tall = scroll()
        XCTAssertTrue(tall.overflows)
        XCTAssertEqual(tall.limit, 78)
        XCTAssertFalse(tall.move(to: -20))
        XCTAssertTrue(tall.move(to: 500))
        XCTAssertEqual(tall.bounds, CGRect(x: 0, y: 78, width: 340, height: 108))
        XCTAssertFalse(tall.move(to: 78), "nothing moves at the end")
        tall.content = 134
        XCTAssertTrue(tall.move(to: tall.offset), "a shorter field pulls the offset back")
        XCTAssertEqual(tall.offset, 26)
    }

    func testAFieldThatFitsDoesNotScrollAndHasNoKnob() {
        var short = scroll(content: 108)
        XCTAssertFalse(short.overflows)
        XCTAssertFalse(short.move(to: 40))
        XCTAssertNil(short.knob)
        XCTAssertNotNil(scroll().knob)
        XCTAssertFalse(LoomTokenScroll(size: CGSize(width: 340, height: 30)).overflows, "an empty field is one row")
    }

    func testAWheelNotchMovesTenPointsAndATrackpadItsOwnDistance() {
        var tall = scroll()
        _ = tall.move(to: 40)
        XCTAssertEqual(tall.wheelTarget(-3, precise: true), 43)
        XCTAssertEqual(tall.wheelTarget(-3, precise: false), 70)
        XCTAssertEqual(tall.wheelTarget(1, precise: false), 30)
    }

    func testRectsFollowTheFieldAndTheOffset() {
        var tall = scroll()
        _ = tall.move(to: 20)
        let field = CGRect(x: 10, y: 50, width: 340, height: 108)
        XCTAssertEqual(tall.hostRect(first.frame, in: field), CGRect(x: 15, y: 34, width: 60, height: 22))
        XCTAssertEqual(tall.visibleRect(first.frame, in: field), CGRect(x: 15, y: 50, width: 60, height: 6), "only the part inside the field is spoken")
        _ = tall.move(to: 30)
        XCTAssertNil(tall.visibleRect(first.frame, in: field))
    }
}
