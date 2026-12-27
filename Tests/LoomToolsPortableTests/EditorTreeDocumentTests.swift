import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import LoomUI
import XCTest

final class EditorTreeDocumentTests: XCTestCase {
    private var tree = EditorTreeState(), screen: LoomRuntime!

    private func open(_ source: String) throws { (screen, tree) = (LoomRuntime(document: try LoomCompiler.compile(source)), EditorTreeState()); load() }

    private func load() { _ = screen.flush(); tree.load(root: screen.root, generation: screen.hierarchyGeneration, scrolls: true) }

    private func element(_ id: String) throws -> Element { try XCTUnwrap(LoomInputLookup.element(id: id, in: screen.root), id) }

    private func values() -> [String: Value] { Dictionary(uniqueKeysWithValues: tree.values(frame: { _ in CGRect(x: 1, y: 2, width: 80, height: 24) }, layers: { _ in 3 })) }

    private func cell(_ element: Element, _ name: String) throws -> Value? {
        guard case let .record(fields) = try XCTUnwrap(values()["rows"]?.asList)[try XCTUnwrap(tree.row(of: element))] else { return nil }
        return fields.first { $0.key == name }?.value
    }

    func testReloadUpdatesTheCellsAndKeepsTheSelection() throws {
        try open(#"state wide = false; VStack { Text("Title").id(wide ? "wide" : "narrow"); Text("Details").id("subtitle").hidden(wide) }"#)
        let title = try element("narrow"), subtitle = try element("subtitle")
        tree.reveal(title)
        for wide in [false, true, false] {
            screen.set("wide", .bool(wide)); load()
            XCTAssertTrue(tree.selected === title)
            XCTAssertEqual(try ["name", "frame", "layers"].map { try cell(title, $0) }, [.string(wide ? "text #wide" : "text #narrow"), "1, 2  80×24", "3"])
            XCTAssertEqual(try ["flags", "dim"].map { try cell(subtitle, $0) }, [.string(EditorTreeModel.flags(subtitle)), .bool(wide || !subtitle.rendered)])
        }
    }

    func testReloadFollowsReorderedRowsAndAReplacedBranch() throws {
        try open(#"state rows = ["a", "b"]; state other = false; VStack { for item in rows key item { Text(item).id(item) }; if other { Text("B").id("second") } else { Text("A").id("first") } }"#)
        for id in ["first", "b", "a"] { tree.reveal(try element(id)) }
        let a = try element("a")
        let (count, first, last) = (tree.rows.count, tree.row(of: a), tree.row(of: try element("first")))
        screen.set("rows", ["b", "a"]); load()
        XCTAssertEqual([tree.rows.count, tree.row(of: try element("b"))], [count, first])
        XCTAssertTrue(tree.selected === a)
        screen.set("other", .bool(true)); load()
        tree.reveal(try element("second"))
        XCTAssertEqual(tree.row(of: try element("second")), last)
    }

    func testRealizedListRowsComeAndGoAndTheSelectionStays() throws {
        try open("ScrollView { List { for i in range(500) { Text(str(i)).frame(height: 40) } } }")
        let list = try XCTUnwrap(screen.lazyForEaches.first), kept = try XCTUnwrap(screen.realize(list, row: 0))
        load()
        tree.reveal(kept)
        let count = tree.rows.count, added = try XCTUnwrap(screen.realize(list, row: 400))
        load()
        XCTAssertNotNil(tree.row(of: added), "realized")
        screen.unrealize(list, row: 400); load()
        XCTAssertEqual([tree.rows.count, tree.row(of: added) ?? -1], [count, -1])
        XCTAssertTrue(tree.selected === kept)
    }

    func testKeysClicksAndClosedBranches() throws {
        let source = #"VStack { VStack { VStack { Text("Deep").id("deep") }.id("middle") }.id("group") }"#
        try open(source)
        func press(_ name: String) { tree.handle("key", [.string(name)]) }
        press("down")
        XCTAssertTrue(tree.selected === screen.root)
        press("down")
        let group = try element("group")
        XCTAssertEqual(tree.row(of: group), 1)
        for open in [false, true] {
            press(open ? "right" : "left")
            load()
            XCTAssertEqual(tree.isOpen(group), open)
        }
        press("up")
        XCTAssertTrue(tree.selected === screen.root)
        tree.handle("toggle", [1, ["option"]]); tree.handle("toggle", [1, ["option"]])
        XCTAssertNotNil(tree.row(of: try element("deep")))
        tree.reveal(try element("deep"))
        for (event, args, chosen) in [("toggle", [1, []], nil), ("select", [1], group), ("select", [-1], nil)] as [(String, [Value], Element?)] {
            tree.handle(event, args)
            XCTAssertTrue(tree.selected === chosen, event)
        }
        try open(source)
        XCTAssertTrue(tree.isOpen(try element("group")), "a new preview opens again")
    }

    func testTypedLettersFindARowAndAreForgottenAfterASecond() throws {
        try open(#"VStack { Text("a").id("apple"); Text("b").id("apricot"); Button("c") { }.id("cherry") }"#)
        for (text, seconds, found) in [("t", 0, "apple"), ("e", 0.5, "apple"), ("t", 2, "apricot"), ("b", 4, "cherry")] {
            tree.type(text, at: Date(timeIntervalSince1970: seconds))
            XCTAssertEqual(tree.selected?.style.id, found, "\(text) at \(seconds)")
        }
    }

    func testOfFiveThousandRowsOnlyThoseNearTheViewAreFramedAndBuilt() throws {
        try open("VStack { for i in range(5000) { Text(str(i)) } }")
        tree.reveal(screen.root.children[0])
        var asked = 0, events: [String] = []
        func framed() -> [(String, Value)] { tree.values(frame: { asked += 1; return $0.frame }, layers: { _ in 1 }) }
        let view = LoomView(document: try LoomCompiler.compile(EditorChromeDocuments.elementTree, trust: .app), frame: CGRect(x: 0, y: 0, width: 800, height: 300), trust: .app)
        view.onEmit = { [unowned self] name, args in events.append(name); tree.handle(name, args) }
        for (name, value) in framed() { view.runtime.set(name, value) }
        view.updateNow()
        XCTAssertGreaterThan(tree.rows.count, 5000)
        XCTAssertLessThan(asked, 100, "a reload")
        XCTAssertNil(LoomInputLookup.element(id: "row-200", in: view.runtime.root), "rows out of sight are not built")
        for name in ["escape", "tab", "return", "up"] { view.runtime.handle("key", [.string(name), []]) }
        XCTAssertEqual(events.filter { $0 != "seen" }, ["pass", "pass", "pass", "key"])
        tree.handle("seen", [200, 300])
        asked = 0
        guard case let .record(far)? = framed()[0].1.asList?[4000] else { return XCTFail("no row") }
        XCTAssertNotEqual(far.first { $0.key == "frame" }?.value, "", "the rows scrolled to are framed")
        XCTAssertLessThan(asked, 100)
        tree = EditorTreeState(); XCTAssertEqual(values()["block"], 0, "a new preview tells the scrolled document what it has framed")
    }
}
