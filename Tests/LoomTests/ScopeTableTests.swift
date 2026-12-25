import XCTest
@testable import LoomCompiler
import LoomCore

final class ScopeTableTests: XCTestCase {
    private struct Steps {
        var state: UInt64
        mutating func next(_ count: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(count))
        }
    }

    private static let alike = (0..<24).map { "a\(100 + $0)z" }

    func testNamesWithOneMarkAreToldApart() {
        XCTAssertEqual(Set(Self.alike.map { ScopeName($0).mark }).count, 1)
        var table = ScopeTable<Int>()
        for (index, name) in Self.alike.enumerated() {
            XCTAssertNil(table[name], name)
            table[name] = index
            for (known, name) in Self.alike[...index].enumerated() { XCTAssertEqual(table[name], known, name) }
        }
        XCTAssertEqual(table.names, Self.alike)
    }

    func testATableAnswersLikeADictionary() {
        let names = ["", "x", "é", "日本", "e\u{301}", "K", "\u{212A}", "$arguments"] + Self.alike + (0..<24).map { "name\($0)" }
        for seed in 1...40 {
            var steps = Steps(state: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15)
            let used = Array(names.prefix(3 + steps.next(names.count - 2)))
            var table = ScopeTable<Int>(), model: [String: Int] = [:]
            for step in 0..<300 {
                let name = used[steps.next(used.count)]
                let value = steps.next(3) == 0 ? nil : step
                table[name] = value
                model[name] = value
                XCTAssertEqual(table.isEmpty, model.isEmpty)
                let asked = used[steps.next(used.count)]
                XCTAssertEqual(table[asked], model[asked], "\(asked) after \(step) steps from \(seed)")
            }
            XCTAssertEqual(table.entries.count, model.count)
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: table.entries.map { ($0.name.text, $0.value) }), model)
            let copy = ScopeTable(model)
            for name in names { XCTAssertEqual(copy[name], model[name], name) }
        }
    }

    func testANameIsFoundHoweverItsAccentsAreWritten() throws {
        let composed = "caf\u{E9}", apart = "cafe\u{301}", kelvin = "\u{212A}"
        XCTAssertNotEqual(Array(composed.utf8), Array(apart.utf8))
        for names in [[composed, apart, composed], [apart, composed, apart], ["K", kelvin, "K"], [kelvin, "K", kelvin]] {
            let source = """
            func next(\(names[0])) {
                let twice = \(names[1]) * 2
                return twice + \(names[2])
            }
            component Shown(\(names[0])) {
                let last = \(names[1])
                Text("\\(last) \\(next(\(names[2])))")
            }
            Shown(\(names[0]): 5)
            """
            XCTAssertEqual(LoomRuntime(document: try LoomCompiler.compile(source)).root?.style.text, "5 15", "\(names)")
        }
    }

    func testTheNearestNameWinsHoweverManyNamesAScopeHas() throws {
        for count in [1, 8, 9, 16] {
            let parameters = (0..<count).map { "p\($0)" }
            let source = """
            func pick(\(parameters.joined(separator: ", "))) {
                let p0 = p0 * 100
                let kept = [1, 2].map(p\(count - 1) => p\(count - 1) + p0)
                return "\\(kept) \\(p\(count - 1))"
            }
            component Shown(\(parameters.joined(separator: ", "))) {
                let last = p\(count - 1)
                VStack {
                    for p0 in [7] { Text("\\(p0) \\(last)") }
                    Text("\\(p0) \\(pick(\(parameters.joined(separator: ", "))))")
                }
            }
            Shown(\(parameters.enumerated().map { "\($0.element): \($0.offset + 1)" }.joined(separator: ", ")))
            """
            let root = try XCTUnwrap(LoomRuntime(document: LoomCompiler.compile(source)).root)
            func texts(_ element: Element) -> [String] { element.children.isEmpty ? [element.style.text] : element.children.flatMap(texts) }
            XCTAssertEqual(texts(root), ["7 \(count)", count == 1 ? "1 [2, 4] 100" : "1 [101, 102] \(count)"], "\(count) names")
        }
    }
}
