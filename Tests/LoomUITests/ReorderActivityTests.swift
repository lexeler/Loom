import AppKit
import XCTest
import LoomCore
import LoomCompiler
@testable import LoomUI

final class ReorderActivityTests: XCTestCase {
    private func view() throws -> LoomView {
        let source = """
        state rows = ["a", "b", "c"]
        VStack(spacing: 0) {
            for row in rows key row {
                Rect().frame(height: 40).fillWidth().background(.accent).id(row)
            }.onMove { emit("move", from, to) }
        }
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 200, height: 120), trust: .app)
        view.updateNow()
        return view
    }

    func testIdlePendingCancelAndUnclaimedRelease() throws {
        let view = try view()
        XCTAssertFalse(view.isReordering)
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.isReordering)
        XCTAssertFalse(view.reorderMouseUp())
        XCTAssertFalse(view.isReordering)
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.isReordering)
        view.cancelReorder(revert: true)
        XCTAssertFalse(view.isReordering)
    }

    func testActiveAndLandingRemainOwnedUntilCompletion() throws {
        let view = try view()
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 70)))
        XCTAssertTrue(view.isReordering)
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 85)))
        XCTAssertTrue(view.reorderMouseUp())
        XCTAssertTrue(view.isReordering)
        XCTAssertTrue(view.reorder?.landing == true)
        view.cancelReorder(revert: false)
        XCTAssertFalse(view.isReordering)
    }

    func testContextRefreshRevertsAHeldDragAndCommitsAReleasedDrop() throws {
        let view = try view()
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .forEach { found = $0 } }
        let list = try XCTUnwrap(found)
        let context = LoomUIContext(theme: .dark, localize: { $0 })
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 70)))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 85)))
        view.update(context: context)
        XCTAssertFalse(view.isReordering)
        XCTAssertEqual(list.children.map { $0.key.text }, ["a", "b", "c"])
        XCTAssertEqual(events, [])
        view.updateNow()
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 70)))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 85)))
        XCTAssertTrue(view.reorderMouseUp())
        view.update(context: context)
        XCTAssertFalse(view.isReordering)
        XCTAssertEqual(events, ["move:0,2"])
    }

    func testBecomingBusyCancelsAStartedDrag() throws {
        let source = """
        state rows = ["a", "b", "c"]
        state pending = false
        VStack(spacing: 0) {
            for row in rows key row {
                Rect().frame(height: 40).fillWidth().background(.accent).id(row)
            }.onMove { emit("move", from, to) }
        }.busy(pending)
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 200, height: 120), trust: .app)
        view.updateNow()
        var events: [String] = []
        view.onEmit = { name, _ in events.append(name) }
        for dragging in [false, true] {
            view.runtime.set("pending", .bool(false))
            view.updateNow()
            view.reorderMouseDown(CGPoint(x: 20, y: 20))
            if dragging { XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 70))) }
            view.runtime.set("pending", .bool(true))
            view.updateNow()
            XCTAssertFalse(view.isReordering)
            XCTAssertFalse(view.reorderMouseUp())
        }
        XCTAssertEqual(events, [])
    }

    func testARowThatShowsNothingDoesNotStopADrag() throws {
        let source = """
        state rows = ["a", "x", "b", "c"]
        VStack(spacing: 0) {
            for row in rows key row {
                if row != "x" { Rect().frame(height: 40).fillWidth().background(.accent).id(row) }
            }.onMove { emit("move", from, to) }
        }
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 200, height: 120), trust: .app)
        view.updateNow()
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 70)))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 100)))
        XCTAssertTrue(view.reorderMouseUp())
        view.update(context: LoomUIContext(theme: .dark, localize: { $0 }))
        XCTAssertEqual(events, ["move:0,3"])
    }

    func testRemovingActiveRowClearsActivity() throws {
        let view = try view()
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 70)))
        XCTAssertTrue(view.isReordering)
        view.runtime.set("rows", .list([.string("z")]))
        view.updateNow()
        XCTAssertFalse(view.isReordering)
    }

    func testInsertingARowAboveADraggedRowCancelsTheDrag() throws {
        let view = try view()
        var events: [String] = []
        view.onEmit = { name, args in events.append(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 70)))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 65)))
        view.runtime.set("rows", .list([.string("x"), .string("a"), .string("b"), .string("c")]))
        view.updateNow()
        XCTAssertFalse(view.isReordering)
        XCTAssertFalse(view.reorderMouseUp())
        XCTAssertEqual(events, [])
    }

    private func countedRows(_ ids: [String], count: Int) -> Value {
        .list(ids.map { .record(["id": .string($0), "count": .int(count)]) })
    }

    private func countedView(lazy: Bool, moved: @escaping (String) -> Void) throws -> LoomView {
        let rows = """
        for row in rows key row.id {
            Text("\\(row.id)\\(row.count)").frame(height: 40).fillWidth().background(.accent).id(row.id)
        }.onMove { emit("move", from, to) }
        """
        let source = """
        state rows = map(["a", "b", "c", "d"], id => ["id": id, "count": 0])
        on count(value) { rows[3].count = value }
        \(lazy ? "ScrollView { List(spacing: 0) { \(rows) } }" : "VStack(spacing: 0) { \(rows) }")
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 0, y: 0, width: 200, height: 160), trust: .app)
        view.onEmit = { name, args in moved(name + ":" + args.map { $0.text }.joined(separator: ",")) }
        view.updateNow()
        return view
    }

    private func rowIDs(_ view: LoomView) -> [String] {
        ["a", "b", "c", "d"].compactMap { id in view.element(id: id).map { (id, view.rect(of: $0).minY) } }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private func dragFirstRowDown(_ view: LoomView) {
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 70)))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 100)))
    }

    func testChangingARowsValueKeepsTheDrag() throws {
        for lazy in [false, true] {
            for wholeList in [false, true] {
                var events: [String] = []
                let view = try countedView(lazy: lazy) { events.append($0) }
                let update = { (count: Int) in
                    if wholeList {
                        view.runtime.set("rows", self.countedRows(["a", "b", "c", "d"], count: count))
                    } else {
                        _ = view.runtime.handle("count", [.int(count)])
                    }
                    view.updateNow()
                }
                dragFirstRowDown(view)
                XCTAssertEqual(rowIDs(view), ["b", "c", "a", "d"])
                update(1)
                XCTAssertTrue(view.isReordering, "lazy \(lazy), whole list \(wholeList)")
                XCTAssertEqual(rowIDs(view), ["b", "c", "a", "d"])
                XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 145)))
                XCTAssertTrue(view.reorderMouseUp())
                update(2)
                XCTAssertEqual(rowIDs(view), ["b", "c", "d", "a"])
                if let r = view.reorder { view.landReorder(r, emit: true) }
                XCTAssertEqual(events, ["move:0,3"])
                update(3)
                XCTAssertEqual(rowIDs(view), ["a", "b", "c", "d"])
            }
        }
    }

    func testChangingTheRowOrderStillCancelsTheDrag() throws {
        for lazy in [false, true] {
            for ids in [["a", "b", "d", "c"], ["a", "b", "c"]] {
                var events: [String] = []
                let view = try countedView(lazy: lazy) { events.append($0) }
                dragFirstRowDown(view)
                view.runtime.set("rows", countedRows(ids, count: 0))
                view.updateNow()
                XCTAssertFalse(view.isReordering)
                XCTAssertEqual(rowIDs(view), ids)
                XCTAssertFalse(view.reorderMouseUp())
                XCTAssertEqual(events, [])
            }
        }
    }

    func testNativeLandingCompletionClearsActivity() throws {
        let view = try view()
        view.reorderMouseDown(CGPoint(x: 20, y: 20))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 70)))
        XCTAssertTrue(view.reorderMouseDragged(CGPoint(x: 20, y: 85)))
        XCTAssertTrue(view.reorderMouseUp())
        XCTAssertTrue(view.isReordering)
        let ended = expectation(description: "native landing completed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            CATransaction.flush()
            ended.fulfill()
        }
        wait(for: [ended], timeout: 3)
        XCTAssertFalse(view.isReordering)
    }
}
