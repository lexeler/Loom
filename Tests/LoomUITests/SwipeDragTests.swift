import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class SwipeDragTests: VisibleWindowTestCase {
    static let behaviour = [
        "onSwipeDrag claims a horizontal swipe over its row like reveal and reports began, changed and ended with progress, velocity and translation",
        "progress is the translation over the row width, clamped to -1...1, negative when the content moves left",
        "only the allowed side starts a drag; the row itself never moves",
        "a vertical swipe scrolls and reports nothing; momentum after the end is swallowed",
        "a swipe that starts over an overflowing horizontal strip in the row is left to the strip",
    ]

    private func make(leading: Bool = true, trailing: Bool = true, strip: Bool = false) throws -> (LoomView, () -> [LoomRecord]) {
        let stripView = strip ? """
                        ScrollView(.horizontal) { HStack(spacing: 0) { for t in range(6) { Rect().fill(.red).frame(width: 150, height: 40) } } }.frame(width: 300, height: 40).id("strip")
        """ : ""
        let source = """
        state rows = [1, 2, 3, 4, 5, 6, 7, 8]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    VStack(spacing: 0, alignment: .leading) {
        \(stripView)
                    }.frame(height: 80).fillWidth().background(.card).id("row\\(r)")
                        .onSwipeDrag(leading: \(leading), trailing: \(trailing)) { emit("drag", r, phase, progress, velocity, translation) }
                }
            }
        }.fillWidth().fillHeight()
        """
        let window = makeWindow(frame: NSRect(x: 0, y: 0, width: 400, height: 330))
        let view = try loomView(source, width: 400, height: 330)
        view.hostedViewsFollowScroll = true
        var clock: CFTimeInterval = 0
        view.revealSampleClock = {
            clock += 0.016
            return clock
        }
        window.contentView = view
        self.window = window
        view.updateNow()
        var events: [LoomRecord] = []
        view.onEmit = { name, args in
            guard name == "drag", args.count == 5 else { return }
            events.append(LoomRecord(["row": args[0], "phase": args[1], "progress": args[2], "velocity": args[3], "translation": args[4]]))
        }
        return (view, { [weak view] in
            view?.updateNow()
            return events
        })
    }

    private static let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4
    private static var clock: UInt64 = 5_000_000_000_000

    private func wheel(dx: CGFloat, dy: CGFloat = 0, phase: Int64, momentum: Int64 = 0, ms: UInt64) -> NSEvent {
        fingerWheel(dx, dy: Int32(dy), phase: phase, momentum: momentum, at: SwipeDragTests.clock + ms * 1_000_000)
    }

    private func swipe(_ view: LoomView, at p: CGPoint, dx: CGFloat, steps: Int = 3, finish: Bool = true) {
        view.scrollWheel(with: wheel(dx: 0, phase: Self.began, ms: 0), at: p)
        for i in 1...steps { view.scrollWheel(with: wheel(dx: dx, phase: Self.changed, ms: UInt64(16 * i)), at: p) }
        if finish { view.scrollWheel(with: wheel(dx: 0, phase: Self.ended, ms: UInt64(16 * steps + 16)), at: p) }
        SwipeDragTests.clock += 10_000_000_000
    }

    private let rowPoint = CGPoint(x: 200, y: 40)

    func testASwipeReportsPhasesWithSignedProgressAndLeavesTheRowInPlace() throws {
        let (view, events) = try make()
        let row = try XCTUnwrap(view.element(id: "row1")?.renderObject as? CALayer)
        swipe(view, at: rowPoint, dx: -40, finish: false)
        XCTAssertEqual(events().map { $0["phase"]?.asString }, ["began", "changed", "changed", "changed"])
        XCTAssertEqual(events().first?["row"]?.asInt, 1)
        let last = try XCTUnwrap(events().last)
        XCTAssertEqual(last["translation"]?.asDouble ?? 0, -120, accuracy: 0.5)
        XCTAssertEqual(last["progress"]?.asDouble ?? 0, -120.0 / 400.0, accuracy: 0.002)
        XCTAssertLessThan(last["velocity"]?.asDouble ?? 0, 0)
        XCTAssertTrue(CATransform3DIsIdentity(row.transform))
        XCTAssertNil(row.animationKeys()?.first { $0.hasPrefix("loom.reveal") })
        XCTAssertFalse(view.isRevealActive)
        view.scrollWheel(with: wheel(dx: 0, phase: Self.ended, ms: 80), at: rowPoint)
        XCTAssertEqual(events().last?["phase"]?.asString, "ended")
        XCTAssertEqual(events().last?["progress"]?.asDouble ?? 0, -0.3, accuracy: 0.002)
    }

    func testProgressIsClampedAndPositiveWhenTheContentMovesRight() throws {
        let (view, events) = try make()
        swipe(view, at: rowPoint, dx: 200, steps: 3)
        let changed = events().filter { $0["phase"]?.asString == "changed" }
        XCTAssertEqual(changed.last?["progress"]?.asDouble, 1)
        XCTAssertGreaterThan(changed.first?["progress"]?.asDouble ?? 0, 0)
        XCTAssertEqual(events().last?["phase"]?.asString, "ended")
    }

    func testOnlyTheAllowedSideStartsADrag() throws {
        let (view, events) = try make(leading: true, trailing: false)
        swipe(view, at: rowPoint, dx: -40)
        XCTAssertTrue(events().isEmpty)
        swipe(view, at: rowPoint, dx: 40)
        XCTAssertEqual(events().first?["phase"]?.asString, "began")
    }

    func testAVerticalSwipeScrollsAndReportsNothing() throws {
        let (view, events) = try make()
        view.scrollWheel(with: wheel(dx: 0, phase: Self.began, ms: 0), at: rowPoint)
        view.scrollWheel(with: wheel(dx: 2, dy: -30, phase: Self.changed, ms: 16), at: rowPoint)
        view.scrollWheel(with: wheel(dx: 0, dy: -30, phase: Self.changed, ms: 32), at: rowPoint)
        view.scrollWheel(with: wheel(dx: 0, phase: Self.ended, ms: 48), at: rowPoint)
        XCTAssertTrue(events().isEmpty)
    }

    func testMomentumAfterTheEndIsSwallowed() throws {
        let (view, events) = try make()
        swipe(view, at: rowPoint, dx: -30)
        let count = events().count
        XCTAssertEqual(events().last?["phase"]?.asString, "ended")
        XCTAssertTrue(view.handleRevealScrollWheel(wheel(dx: -20, phase: 0, momentum: 1, ms: 700), at: rowPoint))
        XCTAssertTrue(view.handleRevealScrollWheel(wheel(dx: -10, phase: 0, momentum: 3, ms: 716), at: rowPoint))
        XCTAssertEqual(events().count, count)
    }

    func testAStripInTheRowKeepsTheSwipe() throws {
        let (view, events) = try make(strip: true)
        let strip = try XCTUnwrap(view.element(id: "strip"))
        let stripPoint = CGPoint(x: view.rect(of: strip).midX, y: view.rect(of: strip).midY)
        swipe(view, at: stripPoint, dx: -40)
        XCTAssertTrue(events().isEmpty)
        swipe(view, at: CGPoint(x: 350, y: 70), dx: -40)
        XCTAssertEqual(events().first?["phase"]?.asString, "began")
    }

    func testAVerticalScrollOrANewSwipeCancelsAnOpenDrag() throws {
        let (view, events) = try make()
        swipe(view, at: rowPoint, dx: -20, finish: false)
        view.closeReveal()
        XCTAssertEqual(events().last?["phase"]?.asString, "cancelled")
    }

    func testTheModifierCompilesToADragReveal() throws {
        let view = try rendered("Rect().frame(height: 40).fillWidth().onSwipeDrag(trailing: true) { emit(\"d\", phase) }.id(\"r\")", width: 200, height: 100)
        guard case let .record(options) = try XCTUnwrap(view.element(id: "r")).style.reveal else { return XCTFail("no reveal record") }
        XCTAssertEqual(options["drag"]?.isTruthy, true)
        XCTAssertEqual(options["trailing"]?.isTruthy, true)
        XCTAssertThrowsError(try LoomCompiler.compile("Rect().onSwipeDrag(style: \"x\") { }"))
    }
}

