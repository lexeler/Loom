#if LOOM_PORTABLE
import Foundation
import LoomCompiler
@testable import LoomCore
import LoomGeometry
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableRowReleaseTests: XCTestCase {
    private final class Rows {
        var prepared: [LoomLazyRowLifetime] = []
        var retired: [LoomLazyRowLifetime] = []
        var onPrepare: (() -> Void)?
        var onRetire: (() -> Void)?

        var live: Set<Value> { Set(prepared.filter { row in !retired.contains { $0 === row } }.map(\.key)) }

        func bind(_ view: LoomView, file: StaticString = #filePath, line: UInt = #line) {
            guard let list = view.runtime.lazyForEaches.first else { return XCTFail("no list", file: file, line: line) }
            XCTAssertTrue(view.bindLazyRowResources(to: list, prepare: { [self] row, _ in
                prepared.append(row)
                onPrepare?()
            }, retire: { [self] row in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertFalse(retired.contains { $0 === row }, "released twice")
                onRetire?()
                retired.append(row)
            }), file: file, line: line)
        }
    }

    private static let list = """
    state first = 0
    state last = 400
    ScrollView { List(spacing: 0) { for row in range(first, last) key row { Rect().frame(width: 50, height: 20).id("row" + str(row)) } } }.frame(height: 100).id("list")
    """
    private let rows = Rows()

    override func tearDown() {
        LoomView.makeSurface = nil
        (rows.onPrepare, rows.onRetire) = (nil, nil)
        super.tearDown()
    }

    private func view(_ source: String = list) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 100, height: 100), trust: .app, rendersInitially: false)
        rows.bind(view)
        view.updateNow()
        XCTAssertFalse(rows.prepared.isEmpty)
        XCTAssertTrue(rows.retired.isEmpty)
        return view
    }

    private func builtRows(_ view: LoomView) -> Set<Value> {
        Set(view.runtime.lazyForEaches.flatMap(\.children).compactMap(view.runtime.rowKey))
    }

    func testDeletedRowsAreReleasedOnceAfterTheUpdate() throws {
        let view = try view(), before = rows.live
        XCTAssertTrue(before.contains(.int(0)))
        view.runtime.set("first", .int(3))
        view.updateNow()
        XCTAssertEqual(Set(rows.retired.map(\.key)), [.int(0), .int(1), .int(2)])
        XCTAssertFalse(view.hasPendingUpdate)
        view.updateNow()
        XCTAssertEqual(rows.retired.count, 3)
        XCTAssertEqual(rows.live, builtRows(view))
    }

    func testRowsFarAwayFromTheScreenAreReleased() throws {
        let view = try view()
        let scroll = try XCTUnwrap(view.element(id: "list"))
        view.scrollByUser(scroll, by: 5000)
        view.updateNow()
        XCTAssertTrue(rows.retired.contains { $0.key == .int(0) })
        XCTAssertEqual(rows.live, builtRows(view))
        XCTAssertFalse(rows.live.contains(.int(0)))
    }

    func testRowsThatLeaveInAFrameOfTheSurfaceAreReleasedWithTheNextFrame() throws {
        let view = try view()
        let scroll = try XCTUnwrap(view.element(id: "list"))
        scroll.scrollOffset.y = 5000
        _ = view.surface.session.layout(in: view.frame.size)
        XCTAssertTrue(rows.retired.isEmpty)
        XCTAssertTrue(view.hasPendingUpdate)
        let passes = view.renderPasses
        view.advanceScrolling()
        XCTAssertEqual(view.renderPasses, passes)
        XCTAssertFalse(view.hasPendingUpdate)
        XCTAssertTrue(rows.retired.contains { $0.key == .int(0) })
        XCTAssertEqual(rows.live, builtRows(view))
    }

    func testAnUpdateFromAReleasedRowWaitsForTheOthers() throws {
        let view = try view(), old = view.runtime, replacement = try LoomCompiler.compile("state other = 1\n" + Self.list)
        let context = view.context
        var bound = 0, updates = 0, asked = false
        rows.onRetire = { [unowned self, unowned view] in
            guard !asked else { return }
            asked = true
            view.update(context: context, document: replacement) { fresh in
                bound += 1
                XCTAssertTrue(self.rows.live.isEmpty)
                self.rows.bind(fresh)
            }
            XCTAssertEqual(bound, 0)
            XCTAssertTrue(view.runtime === old)
        }
        view.onUpdate = { [unowned view] _ in
            updates += 1
            XCTAssertEqual(view.runtime.document, replacement)
        }
        old.set("first", .int(3))
        view.updateNow()
        XCTAssertEqual(bound, 1)
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(view.runtime.document, replacement)
        XCTAssertFalse(rows.live.isEmpty)
        XCTAssertEqual(rows.live, builtRows(view))
    }

    private func replaceTheDocument(reloading: Bool) throws {
        let view = try view(), old = view.runtime, replacement = try LoomCompiler.compile("state other = 1\n" + Self.list)
        let before = rows.prepared.count
        rows.onRetire = { [unowned view] in view.update(context: view.context, document: old.document) }
        let bind: (LoomView) -> Void = { [unowned self] fresh in
            XCTAssertTrue(rows.live.isEmpty)
            XCTAssertFalse(fresh.runtime === old)
            rows.bind(fresh)
        }
        if reloading {
            view.reload(context: view.context, document: replacement, bindLazyRowResources: bind)
        } else {
            view.update(context: view.context, document: replacement, bindLazyRowResources: bind)
        }
        XCTAssertEqual(view.runtime.document, replacement)
        XCTAssertEqual(rows.retired.count, before)
        XCTAssertGreaterThan(rows.prepared.count, before)
        XCTAssertEqual(rows.live, builtRows(view))
        rows.onRetire = nil
    }

    func testAnUpdateReleasesTheOldRowsBeforeItPreparesItsOwn() throws { try replaceTheDocument(reloading: false) }

    func testAReloadReleasesTheOldRowsBeforeItPreparesItsOwn() throws { try replaceTheDocument(reloading: true) }

    func testARowThatIsBeingPreparedCannotReplaceTheDocument() throws {
        let view = try view(), old = view.runtime, replacement = try LoomCompiler.compile("Text(\"Other\")")
        rows.onPrepare = { [unowned view] in view.update(context: view.context, document: replacement) }
        view.runtime.set("first", .int(-3))
        view.updateNow()
        XCTAssertTrue(rows.prepared.contains { $0.key == .int(-3) })
        XCTAssertTrue(view.runtime === old)
    }

    func testAViewThatGoesAwayReleasesAllItsRows() throws {
        weak var gone: LoomView?
        try autoreleasepool {
            let view = try view()
            gone = view
            view.runtime.set("first", .int(2))
            _ = view.runtime.flush()
            XCTAssertTrue(rows.retired.isEmpty)
        }
        XCTAssertNil(gone)
        XCTAssertFalse(rows.retired.isEmpty)
        XCTAssertTrue(rows.live.isEmpty)
        XCTAssertEqual(rows.retired.count, rows.prepared.count)
    }
}
#endif
