import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class PerViewDragThresholdTests: LoomUITestCase {
    private func makeView(slider: String = ".dragThreshold(0)", viewThreshold: CGFloat? = nil) throws -> LoomView {
        let view = try loomView("""
        state downs = 0
        state ups = 0
        state drags = 0
        state ends = 0
        state taps = 0
        state otherDrags = 0
        state fine = true
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 30, height: 240).margin(leading: 14, top: 20)
                .onPress { if pressed { downs += 1 } else { ups += 1 } }
                .onDrag { if ended { ends += 1 } else { drags += 1 } }
                \(slider)
                .id("size-slider")
            Rect().frame(width: 32, height: 32).margin(leading: 100, top: 20)
                .onTap { taps += 1 }
                .id("swatch")
            Rect().frame(width: 60, height: 60).margin(leading: 200, top: 20)
                .onDrag { if !ended { otherDrags += 1 } }
                .id("pad")
        }
        """, width: 400, height: 300, encoded: true)
        if let viewThreshold { view.dragThreshold = viewThreshold }
        return shown(view)
    }

    private func press(_ view: LoomView, _ points: [CGPoint]) {
        view.mouseDown(with: event(view, .leftMouseDown, points[0]))
        for p in points.dropFirst() { view.mouseDragged(with: event(view, .leftMouseDragged, p)) }
        view.mouseUp(with: event(view, .leftMouseUp, points[points.count - 1]))
    }

    func testTapBindsReleaseModifiersAlongsideCoordinates() throws {
        let view = try makeView(slider: #".onTap { taps += contains(modifiers, "shift") && x == 15 && rootY == 120 ? 10 : 1 }"#)
        let point = CGPoint(x: 29, y: 120)
        view.mouseDown(with: event(view, .leftMouseDown, point, flags: .shift))
        view.mouseUp(with: event(view, .leftMouseUp, point, flags: .shift))
        XCTAssertEqual(integer(view, "taps"), 10)
        press(view, [point])
        XCTAssertEqual(integer(view, "taps"), 11)
    }

    func testTapOnPressUsesTheOpeningEvent() throws {
        let view = try makeView(slider: #".tapOnPress().onTap { taps += contains(modifiers, "option") ? 10 : 1 }"#)
        let point = CGPoint(x: 29, y: 120)
        view.mouseDown(with: event(view, .leftMouseDown, point, flags: .option))
        XCTAssertEqual(integer(view, "taps"), 10)
        view.mouseUp(with: event(view, .leftMouseUp, point))
        XCTAssertEqual(integer(view, "taps"), 10)
    }

    func testAZeroThresholdViewGetsOneAndTwoPointMoves() throws {
        let view = try makeView()
        press(view, [CGPoint(x: 29, y: 120), CGPoint(x: 29, y: 121), CGPoint(x: 29, y: 122)])
        XCTAssertEqual(integer(view, "downs"), 1)
        XCTAssertEqual(integer(view, "drags"), 2)
        XCTAssertEqual(integer(view, "ends"), 1)
        XCTAssertEqual(integer(view, "ups"), 1)
    }

    func testWithoutTheModifierTheSameMovesStayBelowTheDefaultThreshold() throws {
        let view = try makeView(slider: "")
        press(view, [CGPoint(x: 29, y: 120), CGPoint(x: 29, y: 121), CGPoint(x: 29, y: 122)])
        XCTAssertEqual(integer(view, "drags"), 0)
        XCTAssertEqual(integer(view, "ends"), 0)
    }

    func testATapElsewhereKeepsTheDefaultSlop() throws {
        let view = try makeView()
        XCTAssertEqual(view.dragThreshold, 3)
        press(view, [CGPoint(x: 116, y: 36), CGPoint(x: 117, y: 36)])
        XCTAssertEqual(integer(view, "taps"), 1, "a 1 pt move during a tap still taps when released inside")
        press(view, [CGPoint(x: 116, y: 36), CGPoint(x: 118, y: 37)])
        XCTAssertEqual(integer(view, "taps"), 2)
        press(view, [CGPoint(x: 116, y: 36), CGPoint(x: 119, y: 36)])
        XCTAssertEqual(integer(view, "taps"), 2, "3 pt is still past the default slop")
        press(view, [CGPoint(x: 116, y: 36)])
        XCTAssertEqual(integer(view, "taps"), 3)
    }

    func testOtherDragViewsKeepTheViewWideThreshold() throws {
        let view = try makeView()
        press(view, [CGPoint(x: 230, y: 50), CGPoint(x: 231, y: 50), CGPoint(x: 232, y: 50)])
        XCTAssertEqual(integer(view, "otherDrags"), 0)
        press(view, [CGPoint(x: 230, y: 50), CGPoint(x: 233, y: 50)])
        XCTAssertEqual(integer(view, "otherDrags"), 1)
    }

    func testThePerViewValueOverridesTheHostThresholdBothWays() throws {
        let view = try makeView(viewThreshold: 10)
        press(view, [CGPoint(x: 29, y: 120), CGPoint(x: 29, y: 121)])
        XCTAssertEqual(integer(view, "drags"), 1)
        press(view, [CGPoint(x: 230, y: 50), CGPoint(x: 236, y: 50)])
        XCTAssertEqual(integer(view, "otherDrags"), 0)

        let wide = try makeView(slider: ".dragThreshold(8)")
        press(wide, [CGPoint(x: 29, y: 120), CGPoint(x: 29, y: 125)])
        XCTAssertEqual(integer(wide, "drags"), 0)
        XCTAssertEqual(integer(wide, "ends"), 0)
        press(wide, [CGPoint(x: 29, y: 120), CGPoint(x: 29, y: 128)])
        XCTAssertEqual(integer(wide, "drags"), 1)
    }

    func testAZeroThresholdViewHandlesADisplacedReleaseOnce() throws {
        let view = try makeView()
        view.mouseDown(with: event(view, .leftMouseDown, CGPoint(x: 29, y: 120)))
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: 29, y: 121)))
        XCTAssertEqual(integer(view, "drags"), 0)
        XCTAssertEqual(integer(view, "ends"), 1)
        press(view, [CGPoint(x: 29, y: 120)])
        XCTAssertEqual(integer(view, "ends"), 1, "a press released without moving is not a drag")
    }

    func testTheThresholdFollowsState() throws {
        let view = try makeView(slider: ".dragThreshold(fine ? 0 : 3)")
        press(view, [CGPoint(x: 29, y: 120), CGPoint(x: 29, y: 121)])
        XCTAssertEqual(integer(view, "drags"), 1)
        view.runtime.set("fine", .bool(false))
        view.updateNow()
        press(view, [CGPoint(x: 29, y: 120), CGPoint(x: 29, y: 121)])
        XCTAssertEqual(integer(view, "drags"), 1)
    }

    func testNegativeAndMissingValuesFallBack() throws {
        let negative = try makeView(slider: ".dragThreshold(-4)")
        XCTAssertEqual(negative.element(withId: "size-slider")?.style.dragThreshold, 0)
        let plain = try makeView(slider: "")
        XCTAssertNil(plain.element(withId: "size-slider")?.style.dragThreshold)
        XCTAssertNil(plain.element(withId: "swatch")?.style.dragThreshold)
    }
}
