import XCTest
@testable import LoomCore

final class SlotFadeTests: XCTestCase {
    private func fade(_ stops: [Double], _ more: [String: Value] = [:]) -> LoomSlotFade? {
        LoomSlotFade(.record(more.merging(["verticalFade": .list(stops.map { .double($0) })]) { $1 }))
    }

    func testStopsStayInOrderInsideTheSlot() {
        XCTAssertEqual(fade([0.25, 0.75])?.locations, [0, 0.25, 0.75, 1])
        XCTAssertEqual(fade([-1, 2])?.locations, [0, 0, 1, 1])
        XCTAssertEqual(fade([0.75, 0.25])?.locations, [0, 0.75, 0.75, 1])
    }

    func testOnlyTwoFiniteStopsMakeAFade() {
        XCTAssertNil(LoomSlotFade(nil))
        XCTAssertNil(LoomSlotFade(.string("row")))
        XCTAssertNil(fade([0.5]))
        XCTAssertNil(fade([0.1, 0.2, 0.3]))
        XCTAssertNil(fade([0.1, .infinity]))
    }

    func testAPositiveDurationAnimatesWithTheNamedCurve() {
        XCTAssertNil(fade([0, 1])?.curve)
        XCTAssertNil(fade([0, 1], ["duration": .double(0)])?.curve)
        XCTAssertEqual(fade([0, 1], ["duration": .double(0.2)])?.curve, LoomCurve(kind: .timing("linear"), duration: 0.2, delay: 0))
        XCTAssertEqual(fade([0, 1], ["duration": .double(0.2), "curve": .string("easeOut")])?.curve, LoomCurve(kind: .timing("easeOut"), duration: 0.2, delay: 0))
    }

    func testAMaskNamesTheCornersWithARadius() {
        XCTAssertEqual(LoomCornerGeometry.wholeMask, 15)
        for mask in UInt(0)...15 {
            func radius(_ corner: UInt) -> CGFloat { mask & corner == 0 ? 0 : 3 }
            XCTAssertEqual(LoomCornerGeometry(topLeading: radius(1), topTrailing: radius(2), bottomLeading: radius(4), bottomTrailing: radius(8)).mask, mask)
        }
    }

    func testOnlyStopsInsideTheSlotHideSomething() {
        for (stops, hides) in [([0, 1], false), ([0.1, 1], true), ([0, 0.9], true), ([0.1, 0.9], true), ([1, 1], true), ([-1, 2], false)] as [([Double], Bool)] {
            XCTAssertEqual(LoomSlotFade.hides(fade(stops)?.locations ?? []), hides, "\(stops)")
        }
        XCTAssertFalse(LoomSlotFade.hides([]))
        XCTAssertEqual(LoomSlotFade.strengths, [0, 1, 1, 0])
    }

    func testAFadeMovesFromTheShownStopsAndStaysWhenNothingChanges() throws {
        let still = try XCTUnwrap(fade([0.25, 0.75])), moving = try XCTUnwrap(fade([0.25, 0.75], ["duration": .double(0.2)])), curve = try XCTUnwrap(moving.curve)
        XCTAssertEqual(still.step(from: nil, shown: nil), .place)
        XCTAssertEqual(still.step(from: [0, 0, 1, 1], shown: [0, 0.1, 1, 1]), .place)
        XCTAssertEqual(moving.step(from: nil, shown: nil), .place)
        XCTAssertEqual(moving.step(from: [0, 0, 1, 1], shown: nil), .move(from: [0, 0, 1, 1], curve))
        XCTAssertEqual(moving.step(from: [0, 0, 1, 1], shown: [0, 0.1, 1, 1]), .move(from: [0, 0.1, 1, 1], curve))
        XCTAssertEqual(moving.step(from: [0, 0.25, 0.75, 1], shown: [0, 0.1, 1, 1]), .stay)
    }

    func testSlotSurfacePlanResolvesFallbackAndPerCornerGeometry() {
        let plain = LoomSlotSurfacePlan(corners: .null, cornerRadius: 0, mask: .null)
        XCTAssertNil(plain.corners)
        XCTAssertEqual(plain.cornerRadius, 0)
        XCTAssertFalse(plain.masksToBounds)
        XCTAssertFalse(plain.continuousCorners)
        XCTAssertNil(plain.fade)

        let uniform = LoomSlotSurfacePlan(corners: .null, cornerRadius: 12, mask: .record(["verticalFade": .list([.double(0.1), .double(0.9)])]))
        XCTAssertNil(uniform.corners)
        XCTAssertEqual(uniform.cornerRadius, 12)
        XCTAssertTrue(uniform.masksToBounds)
        XCTAssertFalse(uniform.continuousCorners)
        XCTAssertEqual(uniform.fade?.locations, [0, Double(Float(0.1)), Double(Float(0.9)), 1])

        let perCorner = LoomSlotSurfacePlan(
            corners: .record(["topLeading": .double(16), "bottomTrailing": .double(6), "curve": .string("continuous")]),
            cornerRadius: 0,
            mask: .null
        )
        XCTAssertEqual(perCorner.corners, LoomCornerGeometry(topLeading: 16, topTrailing: 0, bottomLeading: 0, bottomTrailing: 6))
        XCTAssertEqual(perCorner.cornerRadius, 16)
        XCTAssertTrue(perCorner.masksToBounds)
        XCTAssertTrue(perCorner.continuousCorners)

        let zeroRecord = LoomSlotSurfacePlan(corners: .record(["all": .double(0), "curve": .string("continuous")]), cornerRadius: 8, mask: .null)
        XCTAssertEqual(zeroRecord.cornerRadius, 0)
        XCTAssertFalse(zeroRecord.masksToBounds)
        XCTAssertTrue(zeroRecord.continuousCorners)
    }
}
