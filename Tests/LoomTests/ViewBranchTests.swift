import LoomCompiler
import LoomCore
import XCTest

final class ViewBranchTests: XCTestCase {
    private let row = """
    component Row(title, icon = null) {
      if icon != null { HStack { Image(icon) Text(title) } } else { Text(title).padding(4) }
    }

    """

    private func assertError(_ source: String, _ expected: String, line: UInt = #line) {
        XCTAssertThrowsError(try LoomCompiler.compile(source), line: line) {
            XCTAssertTrue("\($0)".contains(expected), "\($0)", line: line)
        }
    }

    func testABranchThatIsNeverShownIsBuiltOnce() throws {
        func nodes(_ count: Int) throws -> Int {
            let rows = (0..<count).map { "Row(\"row \($0)\")" }.joined(separator: "\n")
            return try LoomCompiler.compile(row + "VStack {\n\(rows)\n}").nodes.count
        }
        XCTAssertEqual(try nodes(40) - nodes(20), 20)
    }

    func testAMistakeInABranchThatIsNeverShownIsReported() {
        assertError("""
        component Row(title, icon = null) {
          if icon != null { Text(missing) } else { Text(title) }
        }
        Row("a")
        """, "missing")
    }

    func testAMistakeInAnArgumentThatOnlyAHiddenBranchReadsIsReported() {
        assertError(row + """
        VStack {
          Row("a")
          Row("b", icon: "c")
          Row("d")
          Row(missing, icon: "c")
        }
        """, "missing")
        assertError("""
        component Badge(count, shown = true) {
          if shown { Text("on") } else { Text(count) }
        }
        component Line(value) { Badge(value) }
        VStack {
          Badge(1)
          Line(2)
          Line([3, missing])
        }
        """, "missing")
    }

    func testAMistakeInViewsForASlotOfAHiddenBranchIsReported() {
        assertError("""
        component Card(open = false) {
          if open { VStack { content } } else { Text("closed") }
        }
        VStack {
          Card { Text("a") }
          Card { Text(missing) }
        }
        """, "missing")
    }

    func testAnArgumentThatDoublesAtEveryLevelStopsAtTheLimit() {
        let levels = (1...28).map { "component Level\($0)(v) { Level\($0 - 1)(v + v) }" }.joined(separator: "\n")
        assertError("""
        state n = 1
        component Level0(v, shown = true) { if shown { Text("on") } else { Text(v) } }
        \(levels)
        VStack { Level0(1) Level28(n) }
        """, "expression too long")
    }

    func testAComponentCanCallItselfUntilItsConditionIsFalse() throws {
        for body in ["if n > 0 { Text(\"\\(n)\") Steps(n - 1) }", "if n == 0 { Text(\"0\") } else { Text(\"\\(n)\") Steps(n - 1) }"] {
            let document = try LoomCompiler.compile("component Steps(n) { \(body) }\nVStack { Steps(3) }")
            let shown = document.nodes[Int(document.root)].children.count
            XCTAssertEqual(shown, body.contains("else") ? 4 : 3)
        }
    }
}
