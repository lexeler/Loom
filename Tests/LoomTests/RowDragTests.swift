import Foundation
import LoomCompiler
@testable import LoomCore
import XCTest

final class RowDragTests: XCTestCase {
    private let ids = ["a", "b", "c", "d"]

    private func rows(_ ids: [String], count: Int) -> Value {
        .list(ids.map { .record(["id": .string($0), "count": .int(count)]) })
    }

    private func open() throws -> (LoomRuntime, Element) {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        state rows = []
        state moved = ""
        VStack(spacing: 0) {
            for row in rows key row.id { Rect().frame(width: 100, height: 40).opacity(1 - row.count * 0.1) }.onMove { moved = "\\(from) \\(to)" }
        }
        """), initialState: ["rows": rows(ids, count: 0)])
        runtime.flush()
        var loop: Element?
        runtime.root.forEachDescendant { if $0.kind == .forEach { loop = $0 } }
        return (runtime, try XCTUnwrap(loop))
    }

    private func lift(_ runtime: LoomRuntime, _ loop: Element) throws -> RowDrag {
        let drag = try XCTUnwrap(RowDrag(loop, loop.children[0], in: runtime, down: .zero, slot: CGRect(x: 0, y: 0, width: 100, height: 40)))
        XCTAssertTrue(drag.lift(at: .zero))
        XCTAssertTrue(drag.moveHole(to: 2))
        return drag
    }

    private func update(_ runtime: LoomRuntime, _ ids: [String], count: Int) {
        runtime.set("rows", rows(ids, count: count))
        runtime.flush()
    }

    func testAFinishedDragMovesTheRowOnceAndShowsTheListOrderAgain() throws {
        let (runtime, loop) = try open(), drag = try lift(runtime, loop)
        update(runtime, ids, count: 1)
        XCTAssertEqual(loop.displayOrder, [1, 2, 0, 3])
        XCTAssertEqual(drag.fate(isBusy: false), .goesOn)
        drag.land()
        update(runtime, ids, count: 2)
        drag.finish(emit: true)
        XCTAssertEqual(runtime.value(of: "moved"), .string("0 2"))
        update(runtime, ids, count: 3)
        XCTAssertNil(loop.displayOrder)
    }

    func testALandedOrForgottenDragScrollsNoFurther() throws {
        for lands in [true, false] {
            let (runtime, loop) = try open()
            var drag: RowDrag? = try lift(runtime, loop), steps = 0
            drag?.scrollOn { steps += 1 }
            RunLoop.main.run(until: Date() + 0.1)
            XCTAssertEqual(steps, 1)
            drag?.scrollOn { steps += 1 }
            if lands { drag?.land() } else { drag = nil }
            RunLoop.main.run(until: Date() + 0.1)
            XCTAssertEqual(steps, 1)
        }
    }

    func testAForgottenDragDoesNotKeepTheOrder() throws {
        let (runtime, loop) = try open()
        _ = try lift(runtime, loop)
        XCTAssertEqual(loop.displayOrder, [1, 2, 0, 3])
        update(runtime, ids, count: 1)
        XCTAssertNil(loop.displayOrder)
    }

    func testANewOrderEndsTheDragAndABusyRowRevertsItUntilItLands() throws {
        let (runtime, loop) = try open(), drag = try lift(runtime, loop)
        XCTAssertEqual(drag.fate(isBusy: true), .reverts)
        drag.land()
        XCTAssertEqual(drag.fate(isBusy: true), .goesOn)
        update(runtime, ["d", "c", "b", "a"], count: 0)
        XCTAssertEqual(drag.fate(isBusy: false), .ends)
        drag.finish(emit: false)
        XCTAssertEqual(runtime.value(of: "moved"), .string(""))
    }

    func testANewOrderBetweenTheDropAndTheLandingTakesTheMoveBack() throws {
        for (ids, moved) in [(["d", "c", "b", "a"], ""), (["b", "c", "d"], ""), (["x", "a", "b", "c", "d"], ""), (self.ids, "0 2")] {
            let (runtime, loop) = try open(), drag = try lift(runtime, loop)
            drag.land()
            update(runtime, ids, count: 0)
            drag.finish(emit: true)
            XCTAssertEqual(runtime.value(of: "moved"), .string(moved), ids.joined())
            update(runtime, ids, count: 1)
            XCTAssertNil(loop.displayOrder)
            XCTAssertEqual(loop.children.map(\.key.text), ids)
        }
    }
}
