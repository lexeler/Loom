import LoomCompiler
import LoomCore
import XCTest

final class UnreachableNodeTests: XCTestCase {
    private func reachable(_ document: Document) -> Set<Int32> {
        var found: Set<Int32> = [document.root], queue = [document.root]
        while let index = queue.popLast() {
            for child in document.nodes[Int(index)].children where found.insert(child).inserted { queue.append(child) }
        }
        return found
    }

    func testADocumentHoldsOnlyTheNodesOfItsTree() throws {
        let document = try LoomCompiler.compile("""
        state open = false
        component Card(title, icon = null, plain = false) {
          if icon != null { HStack { Image(icon) Text(title) } } else if plain { Text(title) } else { VStack { Text(title) Rect().frame(height: 1) } }
        }
        VStack {
          Card("a")
          Card("b", icon: "star")
          Card("c", plain: true)
          if open { Card("d") } else { if false { Text("e") } else { Card("f", plain: true) } }
          for item in ["g", "h"] { Card(item) }
        }
        """)
        XCTAssertEqual(reachable(document).count, document.nodes.count)
    }

    func testAKnownConditionLeavesTheSameNodesAsTheShownBranchAlone() throws {
        let shown = "Text(\"a\") HStack { Text(\"b\") Text(\"c\") }"
        let hidden = "ScrollView { Text(\"d\") Text(\"e\") }"
        let expected = try LoomCompiler.compile("VStack { Text(\"first\") \(shown) Text(\"last\") }")
        for branches in ["if true { \(shown) } else { \(hidden) }", "if false { \(hidden) } else { \(shown) }"] {
            let document = try LoomCompiler.compile("VStack { Text(\"first\") \(branches) Text(\"last\") }")
            XCTAssertEqual(document.nodes, expected.nodes)
            XCTAssertEqual(document.root, expected.root)
            XCTAssertEqual(try Document(data: document.encoded()), document)
        }
    }

    func testPlacesInTheSourceStayWithTheirNodes() throws {
        let source = """
        component Title(text) { Text(text) }
        VStack {
          if false { HStack { Text("hidden") Title("hidden too") } }
          Title("shown")
          Rect().frame(height: 1)
        }
        """
        let (document, map) = try LoomCompiler.compileWithSourceMap(source)
        let symbols = try XCTUnwrap(document.symbols)
        func index(_ kind: NodeKind) throws -> Int32 { Int32(try XCTUnwrap(document.nodes.firstIndex { $0.kind == kind })) }
        XCTAssertEqual(document.nodes.count, 3)
        XCTAssertEqual(symbols.nodeSites[try index(.text)]?.line, 1)
        XCTAssertEqual(symbols.componentChain(ofNode: try index(.text)).map(\.site?.line), [4])
        XCTAssertEqual(symbols.nodeSites[try index(.rect)]?.line, 5)
        XCTAssertEqual(symbols.componentChain(ofNode: try index(.rect)), [])
        XCTAssertEqual(Set(symbols.nodeSites.keys), [0, 1, 2])
        XCTAssertEqual(Set(map.keys), [0, 1, 2])
        let bytes = Array(source.utf8), range = try XCTUnwrap(map[try index(.rect)])
        XCTAssertTrue(String(decoding: bytes[range], as: UTF8.self).hasPrefix("Rect()"))
    }

    func testALayerForAShaderIsNamedByItsNewIndex() throws {
        let document = try LoomCompiler.compile("""
        HStack {
          if false { VStack { Text("hidden") }.id("amount") }
          VStack { Text("1") }.id("amount")
          Media("diamond").snapshotSource(["amount"], padding: 2).frame(width: 40, height: 40)
        }
        """, trust: .app)
        let layers = try XCTUnwrap(document.meta["shaderTextureLayers"]?.asList).compactMap(\.asInt)
        XCTAssertEqual(layers.map { document.nodes[$0].kind }, [.vstack])
        XCTAssertEqual(layers.map { document.nodes[$0].prop(.id) }, [.constant(.string("amount"))])
    }

    func testAContractSeesTheViewsOfABranchThatIsNotShown() throws {
        let source = { (cutout: String) in "component Frame(cutout) { VStack { if cutout != \"\" { Rect().id(\"scrim\").accessibilityRole(\"image\") } else { Rect().id(\"border\") } } }\nFrame(\"\(cutout)\")" }
        let contract = LoomComponentContract(name: "Frame", family: "media", version: 1, summary: "", parameters: ["cutout"], events: [:], ids: ["scrim", "border"], roles: ["image"], sample: "\"\"")
        let plain = try LoomCompiler.compile(source("")), cut = try LoomCompiler.compile(source("M0 0"))
        XCTAssertEqual(plain.nodes.count, 4)
        XCTAssertEqual(reachable(plain).count, 2)
        for document in [plain, cut, try Document(data: plain.encoded())] {
            XCTAssertNil(contract.violation(in: document))
            XCTAssertEqual(LoomScreenContract(document).ids, ["border", "scrim"])
        }
        XCTAssertTrue(LoomScreenContract(cut).accepts(LoomScreenContract(plain)))
        XCTAssertEqual(try LoomCompiler.compile("VStack { if false { Rect().id(\"a\") } else { Rect().id(\"a\") } }").nodes.count, 2)
        XCTAssertTrue(plain.meta.isEmpty)
    }

    func testAHiddenViewStillTurnsPixelSnappingOn() throws {
        let document = try LoomCompiler.compile("VStack { if false { Text(\"a\").pixelSnap() } Text(\"b\") }")
        XCTAssertEqual(document.meta["pixelSnap"], .bool(true))
        XCTAssertEqual(document.nodes.count, 2)
    }

    func testAContractSeesTheNamesOfEachUseOfAComponentThatHidesThem() throws {
        func ids(_ body: String, _ uses: String, _ other: String = "") throws -> [String] {
            let document = try LoomCompiler.compile("\(other)component Row(name, shown = false) { \(body) }\nVStack { \(uses) }")
            XCTAssertEqual(LoomScreenContract(try Document(data: document.encoded())), LoomScreenContract(document))
            return LoomScreenContract(document).ids
        }
        let direct = "if shown { Text(name).id(name) } else { Text(name) }"
        XCTAssertEqual(try ids(direct, "Row(\"a\") Row(\"b\") Row(\"c\")"), ["a", "b", "c"])
        XCTAssertEqual(try ids(direct, "Row(\"a\", shown: true) Row(\"b\") Row(\"c\", shown: true)"), ["a", "b", "c"])
        let nested = "if shown { VStack { if name == \"b\" { Text(\"x\") } else { Text(name).id(\"row-\" + name) } } } else { Text(name) }"
        XCTAssertEqual(try ids(nested, "Row(\"a\") Row(\"b\") Row(\"c\")"), ["row-a", "row-b", "row-c"])
        XCTAssertEqual(try ids("if shown { Text(name).id(\"title\") } else { Text(name) }", "Row(\"a\") Row(\"b\")"), ["title"])
        let inner = "if shown { Mark(name) Mark(\"fixed\") } else { Text(name) }"
        let mark = "component Mark(id, visible = false) { if visible { Text(id).id(id) } else { Text(id) } }\n"
        XCTAssertEqual(try ids(inner, "Row(\"a\") Mark(\"b\") Row(\"b\") Row(\"c\") Row(\"c\")", mark), ["a", "b", "c", "fixed"])
        XCTAssertEqual(try ids(inner, "Mark(\"a\") Row(\"a\") Row(\"b\") Mark(\"d\")", mark), ["a", "b", "d", "fixed"])
        for body in ["let key = name + \"!\" if shown { Text(key).id(key) }", "if shown { let key = name + \"!\" Text(key).id(key) }", "let row = [\"key\": name + \"!\"] if shown { Text(name).id(row.key) }"] {
            XCTAssertEqual(try ids("VStack { \(body) }", "for item in rows { Row(item) } Row(\"a\") Row(\"b\") for item in rows { Row(item) }", "state rows = [\"x\"]\n"), ["a!", "b!"])
            XCTAssertEqual(try ids("VStack { \(body) }", "Row(\"a\") Row(\"b\") Row(\"c\", shown: true) Row(\"b\")"), ["a!", "b!", "c!"])
            let outer = "component Outer(title, open = false) { VStack { if open { Row(title) Row(\"in-\" + title) } } }\n"
            XCTAssertEqual(try ids("VStack { \(body) }", "Outer(\"a\") Outer(\"b\") Outer(\"a\", open: true)", outer), ["a!", "b!", "in-a!", "in-b!"])
        }
        let joined = "let key = name + \"!\" if shown { VStack { slot part(key) } } else { Text(name) }"
        XCTAssertEqual(try ids(joined, "Row(\"a\") { slot part(key) { Text(key).id(\"s\" + key) } } Row(\"b\") { slot part(key) { Text(key).id(\"t\" + key) } }"), ["sa!", "tb!"])
    }

    func testAContractSeesTheRolesOfEachUseOfAComponentThatHidesThem() throws {
        let document = try LoomCompiler.compile("""
        component Mark(role, shown = false) { VStack { if shown { Rect().frame(width: 4).accessibility(role: role) } } }
        VStack { Mark("image") Mark("button") Mark("image") }
        """)
        let contract = LoomComponentContract(name: "Mark", family: "media", version: 1, summary: "", parameters: [], events: [:], ids: [], roles: ["image", "button"], sample: "")
        XCTAssertNil(contract.violation(in: document))
    }
}
