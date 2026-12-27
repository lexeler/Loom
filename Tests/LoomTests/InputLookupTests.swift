import LoomCompiler
import LoomCore
import XCTest

final class InputLookupTests: XCTestCase {
    private func root(_ source: String) throws -> Element {
        try LoomTests.root(source, trust: .app)
    }

    private func element(_ id: String, in root: Element) throws -> Element {
        try XCTUnwrap(root.descendant(id: id), id)
    }

    func testAnIdNamesTheInputOrTheFirstTextFieldInside() throws {
        let root = try root("""
        VStack {
            HStack { Text("Name").id("label"); TimePicker(value: ["hours": 1, "minutes": 2]).id("time"); HStack { TextField("a").id("a") }; TextField("b").id("b") }.id("row")
        }
        """)
        XCTAssertEqual(LoomInputLookup.input(at: try element("time", in: root))?.style.id, "time")
        XCTAssertEqual(LoomInputLookup.input(at: try element("b", in: root))?.style.id, "b")
        XCTAssertEqual(LoomInputLookup.input(at: try element("row", in: root))?.style.id, "a")
        XCTAssertNil(LoomInputLookup.input(at: try element("label", in: root)))
    }

    func testAPressReachesAFieldBesideItOrTwoLevelsBelow() throws {
        let root = try root("""
        VStack {
            HStack { Rect().id("icon"); HStack { TextField("Hidden").id("hidden") }.hidden(true); HStack { Rect().id("deep"); TextField("a").id("a") }.id("inner") }.id("row")
            VStack { Rect().id("far") }.id("other")
        }.id("form")
        """)
        func near(_ id: String) throws -> String? { LoomInputLookup.near(try element(id, in: root)) { $0.style.id } }
        XCTAssertEqual(try near("a"), "a")
        XCTAssertEqual(try near("deep"), "a")
        XCTAssertEqual(try near("icon"), "a")
        XCTAssertEqual(try near("row"), "a")
        XCTAssertNil(try near("far"))
        XCTAssertNil(try near("other"), "the field is three levels below the form")
    }

    func testAFieldThatCannotOpenGivesTheParentOneMoreTry() throws {
        let root = try root("""
        HStack { Pager(selection: 1) { HStack { Rect().id("back"); TextField("Off").id("off") }; TextField("a").id("a") }; HStack { Rect().id("gap"); TextField("b").id("b") }.id("inner") }
        """)
        var asked: [String] = []
        XCTAssertNil(LoomInputLookup.near(try element("back", in: root)) { asked.append($0.style.id); return $0 })
        let found = LoomInputLookup.near(try element("inner", in: root)) { field -> String? in
            asked.append(field.style.id)
            return field.style.id == "a" ? "a" : nil
        }
        XCTAssertEqual(found, "a")
        XCTAssertEqual(asked, ["b", "a"])
    }

    func testAPressDoesNotReachTimeAndCodeFields() throws {
        let root = try root("HStack { Rect().id(\"gap\"); TimePicker(value: [\"hours\": 1, \"minutes\": 2]).id(\"time\"); CodeField(count: 4).id(\"code\") }")
        XCTAssertNil(LoomInputLookup.near(try element("gap", in: root)) { $0.style.id })
        XCTAssertEqual(LoomInputLookup.first(in: root) { $0.style.id }, "time")
    }

    func testTheFirstInputIsEnabledAndCanOpen() throws {
        let root = try root("""
        VStack { TextField("a").id("a").disabled(true); Pager(selection: 1) { TextField("Off").id("off"); HStack { TextField("b").id("b"); TextField("c").id("c") } }; TextField("d").id("d") }
        """)
        XCTAssertEqual(LoomInputLookup.first(in: root) { $0.style.id }, "b")
        XCTAssertEqual(LoomInputLookup.first(in: root) { $0.style.id == "b" ? nil : $0.style.id }, "c")
        XCTAssertNil(LoomInputLookup.first(in: root) { _ in nil as String? })
    }
}
