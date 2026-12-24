import XCTest
import LoomCompiler
@testable import LoomCore

final class ListOpsRowHeightRefreshTests: XCTestCase {
    func testCompactStateAndStructuralListOpsRefreshUnrealizedHeights() throws {
        try checkCompactState(with: [.remove(key: 1), .insert(at: 1, record: ["id": 4, "extra": 7])],
                              expectedKeys: [2, 4, 3], expectedHeights: [22, 27, 23])
    }

    func testCompactStateAndListPatchRefreshUntouchedUnrealizedHeights() throws {
        try checkCompactState(with: [.patch(key: 2, fields: ["extra": 8])],
                              expectedKeys: [1, 2, 3], expectedHeights: [21, 28, 23])
    }

    private func checkCompactState(with ops: [LoomListOp], expectedKeys: [Int], expectedHeights: [CGFloat]) throws {
        let document = try LoomCompiler.compile("""
            state compact = false
            state rows = [["id": 1, "extra": 1], ["id": 2, "extra": 2], ["id": 3, "extra": 3]]
            ScrollView {
                List(spacing: 0) {
                    for row in rows key row.id {
                        Rect().frame(height: (compact ? 20 : 40) + row.extra)
                    }.rowHeight((compact ? 20 : 40) + row.extra)
                }
            }
            """, trust: .app)
        let runtime = LoomRuntime(document: document, trust: .app)
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        let engine = LayoutEngine(measurer: Measurer())
        let size = CGSize(width: 320, height: 72)
        engine.layout(runtime.root, in: size)
        XCTAssertTrue(list.offsetsValid)
        XCTAssertEqual(list.rowHeights, [41, 42, 43])
        XCTAssertTrue(try XCTUnwrap(list.lazyRows).allSatisfy { $0 == nil })

        runtime.set("compact", .bool(true))
        XCTAssertTrue(runtime.applyListOps("rows", ops))
        _ = runtime.flush()
        engine.layout(runtime.root, in: size)

        XCTAssertEqual(runtime.rowKeys(list), expectedKeys.map(Value.int))
        XCTAssertEqual(list.rowHeights, expectedHeights)
        XCTAssertEqual(list.rowOffsets, [0, expectedHeights[0], expectedHeights[0] + expectedHeights[1]])
        XCTAssertTrue(try XCTUnwrap(list.lazyRows).allSatisfy { $0 == nil })
    }

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }
}
