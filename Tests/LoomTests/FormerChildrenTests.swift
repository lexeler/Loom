import LoomCompiler
import LoomCore
import XCTest

final class FormerChildrenTests: XCTestCase {
    private func former(_ view: String, _ name: String, _ value: Value) throws -> [[String]] {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("state on = true\nstate rows = [\"a\", \"b\", \"c\"]\n\(view)"))
        _ = runtime.flush()
        runtime.set(name, value)
        let result = runtime.flush()
        XCTAssertTrue(result.removed.allSatisfy { $0.parent == nil })
        return result.formerChildren.map { parent, children -> [String] in
            XCTAssertNotEqual(parent.children.map(ObjectIdentifier.init), children.map(ObjectIdentifier.init))
            return children.map { ($0.kind == .group ? $0.children[0] : $0).style.text }
        }
    }

    private func rows(_ names: String...) -> Value { .list(names.map { .string($0) }) }

    func testAParentThatLosesAChildNamesTheChildrenItHad() throws {
        XCTAssertEqual(try former("VStack { if on { Text(\"a\") Text(\"b\") } Text(\"c\") }", "on", .bool(false)), [["a", "b"]])
        let list = "VStack { for row in rows key row { Text(row) } }"
        XCTAssertEqual(try former(list, "rows", rows("a", "c")), [["a", "b", "c"]])
        XCTAssertEqual(try former(list, "rows", rows("d", "c", "e")), [["a", "b", "c"]])
        XCTAssertEqual(try former(list, "rows", rows("a")), [["a", "b", "c"]])
    }

    func testAParentThatKeepsItsChildrenIsNotNamed() throws {
        let list = "VStack { for row in rows key row { Text(row) } }"
        XCTAssertEqual(try former(list, "rows", rows("c", "a", "b", "d")), [])
    }

    func testALazyListIsNotNamed() throws {
        let document = try LoomCompiler.compile("state rows = [\"a\", \"b\", \"c\"]\nList { for row in rows key row { Rect().frame(height: 20) } }")
        let session = LoomLayoutSession(document: document, measurer: FixedMeasurer(), visibleRowsOnly: true)
        var results: [UpdateResult] = []
        session.flushed = { result, _ in results.append(result) }
        _ = session.layout(in: CGSize(width: 100, height: 100))
        session.runtime.set("rows", rows("a", "c"))
        _ = session.layout(in: CGSize(width: 100, height: 100))
        XCTAssertFalse(results.flatMap(\.removed).isEmpty)
        XCTAssertTrue(results.allSatisfy(\.formerChildren.isEmpty))
    }
}
