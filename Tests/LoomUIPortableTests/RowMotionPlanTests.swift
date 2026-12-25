import Foundation
import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class RowMotionPlanTests: XCTestCase {
    private func policy(_ source: String) throws -> LoomRowMotionPolicy {
        LoomRowMotionPolicy(document: try LoomCompiler.compile(source + "\nSpacer()"))
    }

    func testMergingKeepsTheFirstAnchorAndTheLastOffset() {
        var plan = LoomRowMotionPlan(slides: true, fadeIn: ["a"], enterOffset: ["a": 10, "b": 4], anchor: "x")
        plan.merge(LoomRowMotionPlan(resizes: true, fadeIn: ["b"], fadeOut: ["c"], enterOffset: ["a": -6], follows: true, anchor: "y", clips: ["d"]))
        XCTAssertTrue(plan.slides && plan.resizes && plan.follows)
        XCTAssertEqual(plan.fadeIn, ["a", "b"])
        XCTAssertEqual(plan.fadeOut, ["c"])
        XCTAssertEqual(plan.enterOffset, ["a": -6, "b": 4])
        XCTAssertEqual(plan.anchor, "x")
        XCTAssertEqual(plan.clips, ["d"])
        XCTAssertFalse(plan.isEmpty)
        XCTAssertTrue(LoomRowMotionPlan(follows: true, anchor: "x", clips: ["d"]).isEmpty)
    }

    func testAPolicyWithoutADocumentOrWithShortTablesDoesNothing() throws {
        for policy in [LoomRowMotionPolicy(document: nil), try policy("state entryDirectives = [1, 2]\nstate clippingDirectives = [true]")] {
            XCTAssertEqual(policy.duration, 0.2)
            XCTAssertEqual(policy.curveName, "easeOut")
            XCTAssertEqual(policy.resizeTolerance, 0.5)
            XCTAssertEqual(policy.entry(of: 1, in: LoomRowMotionPlan(slides: true, resizes: true, fadeIn: [1], fadeOut: [1], enterOffset: [1: 3]), captured: true, hosted: true), [])
            XCTAssertFalse(policy.clips(1, in: LoomRowMotionPlan(clips: [1]), wasClipping: true, hosted: true))
        }
    }

    func testEveryFactOfARowPicksItsOwnDirective() throws {
        let policy = try policy("meta duration = 0.3\nmeta curve = \"linear\"\nmeta resizeTolerance = 2\nstate entryDirectives = map(range(128), i => i)\nstate clippingDirectives = map(range(32), i => i == 27)")
        XCTAssertEqual(policy.duration, 0.3)
        XCTAssertEqual(policy.curveName, "linear")
        func facts(_ plan: LoomRowMotionPlan, captured: Bool = false, hosted: Bool = false) -> Int {
            policy.entry(of: 7, in: plan, captured: captured, hosted: hosted).rawValue
        }
        XCTAssertEqual(facts(LoomRowMotionPlan()), 0)
        XCTAssertEqual(facts(LoomRowMotionPlan(slides: true)), 1)
        XCTAssertEqual(facts(LoomRowMotionPlan(resizes: true)), 2)
        XCTAssertEqual(facts(LoomRowMotionPlan(), captured: true), 4)
        XCTAssertEqual(facts(LoomRowMotionPlan(enterOffset: [7: 0])), 8)
        XCTAssertEqual(facts(LoomRowMotionPlan(), hosted: true), 16)
        XCTAssertEqual(facts(LoomRowMotionPlan(fadeIn: [7])), 32)
        XCTAssertEqual(facts(LoomRowMotionPlan(fadeIn: [7], fadeOut: [7])), 96)
        XCTAssertEqual(facts(LoomRowMotionPlan(fadeIn: [8], fadeOut: [7], enterOffset: [8: 1])), 0)
        XCTAssertTrue(policy.clips(7, in: LoomRowMotionPlan(clips: [7]), wasClipping: true, hosted: false))
        XCTAssertFalse(policy.clips(7, in: LoomRowMotionPlan(clips: [8]), wasClipping: true, hosted: false))
        XCTAssertFalse(policy.clips(7, in: LoomRowMotionPlan(clips: [7]), wasClipping: false, hosted: false))
        XCTAssertFalse(policy.clips(7, in: LoomRowMotionPlan(clips: [7]), wasClipping: true, hosted: true))
        let row = CGRect(x: 0, y: 0, width: 100, height: 40)
        XCTAssertFalse(policy.reshapes(row, to: CGRect(x: 9, y: 90, width: 102, height: 38)))
        XCTAssertTrue(policy.reshapes(row, to: CGRect(x: 0, y: 0, width: 100, height: 42.5)))
        XCTAssertTrue(policy.reshapes(row, to: CGRect(x: 0, y: 0, width: 97, height: 40)))
    }

    func testARowStartsFromItsOldFrameOrItsOffset() {
        let old = CGRect(x: 0, y: 10, width: 50, height: 20)
        let target = CGRect(x: 0, y: 100, width: 50, height: 20)
        func start(_ entry: LoomRowEntry, captured: CGRect? = old, offset: CGFloat? = 30, down: CGFloat = 1) -> CGRect? {
            entry.start(captured: captured, target: target, offset: offset, down: down)
        }
        XCTAssertEqual(start([.stays, .enters]), old)
        XCTAssertNil(start([.stays, .enters], captured: nil))
        XCTAssertEqual(start(.enters)?.minY, 130)
        XCTAssertEqual(start(.enters, down: -1)?.minY, 70)
        XCTAssertNil(start(.enters, offset: nil))
        XCTAssertNil(start(.fades))
    }

    func testAStepStartsClipsAndHoldsPartsOnlyWhenThePlanAndTheSizeAskForIt() throws {
        let policy = try policy("state entryDirectives = map(range(128), i => floor(i / 4) % 2 == 1 ? i % 2 : (floor(i / 8) % 2 == 1 ? 2 : 0))\nstate clippingDirectives = map(range(32), i => i >= 8)")
        let part = NSObject(), old = CGRect(x: 0, y: 10, width: 50, height: 20), slides = LoomRowMotionPlan(slides: true, resizes: true), clips = LoomRowMotionPlan(slides: true, resizes: true, clips: [7])
        let grown = CGRect(x: 0, y: 40, width: 50, height: 50), wider = CGRect(x: 0, y: 40, width: 90, height: 20), close = CGRect(x: 0, y: 40, width: 50, height: 20.4)
        let cases: [(plan: LoomRowMotionPlan, target: CGRect, wasClipping: Bool, start: CGFloat?, clipsFrom: CGFloat?, holdsParts: Bool)] = [
            (LoomRowMotionPlan(fadeIn: [9]), grown, true, nil, nil, false),
            (LoomRowMotionPlan(slides: true, clips: [7]), grown, true, 10, nil, true),
            (LoomRowMotionPlan(resizes: true, clips: [7]), grown, false, nil, 20, false),
            (slides, grown, false, 10, nil, true), (slides, grown, true, 10, 20, true), (clips, grown, false, 10, 20, true),
            (clips, wider, true, 10, nil, true), (clips, close, true, 10, nil, false),
        ]
        for (index, row) in cases.enumerated() {
            let captured = LoomRowCapture(frame: old, wasClipping: row.wasClipping, drawnFrames: [:], nativeFrames: [:], inner: [ObjectIdentifier(part): 12])
            let step = policy.step(of: 7, in: row.plan, captured: captured, target: row.target, hosted: false, down: 1)
            XCTAssertEqual([step.start?.minY, step.clipsFrom], [row.start, row.clipsFrom], "\(index)")
            XCTAssertEqual(step.holdsParts, row.holdsParts, "\(index)")
        }
        let entering = policy.step(of: 7, in: LoomRowMotionPlan(resizes: true, enterOffset: [7: 30], clips: [7]), captured: nil, target: grown, hosted: false, down: -1)
        XCTAssertEqual(entering.start, grown.offsetBy(dx: 0, dy: -30))
        XCTAssertNil(entering.clipsFrom)
        XCTAssertFalse(entering.holdsParts)
        XCTAssertEqual(entering.entry, .enters)
    }

    func testCurveNamesOfDocumentsAreNamesCoreAnimationKnows() throws {
        let names = ["linear", "easeIn", "easeOut", "easeInOut", "easeInEaseOut", "default", "bouncy"]
        let known = ["linear", "easeIn", "easeOut", "easeInEaseOut", "easeInEaseOut", "default", "default"]
        XCTAssertEqual(try names.map { try policy("meta curve = \"\($0)\"").curveName }, known)
    }

    func testTheKeepMarginIsRaisedOnceAndRestoredByTheLastMotion() throws {
        var margin = LoomRowKeepMargin()
        XCTAssertNil(margin.raise(200, to: 200))
        XCTAssertNil(margin.scheduleRestore())
        XCTAssertEqual(margin.raise(50, to: 200), 200)
        let first = try XCTUnwrap(margin.scheduleRestore())
        XCTAssertEqual(margin.raise(200, to: 300), 300)
        let second = try XCTUnwrap(margin.scheduleRestore())
        XCTAssertNil(margin.finish(first, keep: 300))
        XCTAssertEqual(margin.finish(second, keep: 300), 50)
        XCTAssertNil(margin.scheduleRestore())
        XCTAssertEqual(margin.raise(50, to: 200), 200)
        XCTAssertNil(margin.finish(try XCTUnwrap(margin.scheduleRestore()), keep: 80))
        XCTAssertNil(margin.scheduleRestore())
    }
    func testAKeepMarginTheHostSetsDuringAMotionIsKept() throws {
        var margin = LoomRowKeepMargin()
        XCTAssertEqual(margin.raise(50, to: 200), 200)
        _ = margin.scheduleRestore()
        XCTAssertEqual(margin.raise(80, to: 200), 200)
        XCTAssertEqual(margin.finish(try XCTUnwrap(margin.scheduleRestore()), keep: 200), 80)
    }

    func testAMarginRaisedAgainWhileARestoreWaitsStillComesDown() throws {
        var margin = LoomRowKeepMargin()
        XCTAssertEqual(margin.raise(50, to: 200), 200)
        let first = try XCTUnwrap(margin.scheduleRestore())
        XCTAssertEqual(margin.raise(200, to: 300), 300)
        XCTAssertNil(margin.finish(first, keep: 300))
        XCTAssertEqual(margin.finish(try XCTUnwrap(margin.scheduleRestore()), keep: 300), 50)
    }
}
