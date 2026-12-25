import LoomCore
import XCTest
@testable import LoomCompiler

final class RowEffectLintTests: XCTestCase {
    private let declarations = """
    state rows = []
    state selected = ""
    state strength = 4
    component Badge(title) { Text(title).glass(radius: 9) }
    component Tile(row, lit = false) { VStack { Text(row.name) }.glass(radius: row.radius, tint: lit ? "accent" : "card") }

    """

    private func found(_ view: String) throws -> [CompileError] {
        var warnings: [CompileError] = []
        _ = try LoomCompiler.compile(declarations + view, warnings: { warnings.append($0) })
        return warnings.filter { $0.message.contains("in every row of a List") }
    }

    private func list(_ row: String) -> String { "ScrollView { List { for row in rows key row.id {\n\(row)\n} } }" }

    func testAnEffectInEveryRowIsReportedOnceAtItsView() throws {
        let cases = [
            ("Text(row.name).glass(radius: 12)", "glass in every row"),
            ("Tile(row)", "glass in every row"),
            ("HStack { Text(row.name); Badge(title: row.time) }", "glass in every row"),
            ("Text(row.name).backdrop(blur: 20)", "a backdrop in every row"),
            ("Text(row.name).backdrop(tint: row.dark ? \"black\" : row.tint, blur: 20)", "a backdrop in every row"),
            ("Text(row.name).glass(radius: row.big ? 20 : 9, tint: row.tint)", "glass in every row"),
            ("Text(row.name).glass(radius: row.size / 2, tint: row.tint)", "glass in every row"),
            ("Image(row.image).blur(6)", "blur in every row"),
            ("Text(row.name).shadow(radius: 4, path: false)", "shadow(path: false) in every row"),
            ("Text(row.name).colorEffect(\"shimmer\", \"white\", animated: true)", "an animated shader in every row"),
            ("Text(row.name).colorEffect(\"tint\", row.tint, animated: true)", "an animated shader in every row"),
        ]
        for (row, message) in cases {
            let warnings = try found(list(row))
            XCTAssertEqual(warnings.count, 1, row)
            XCTAssertEqual(warnings.first?.message.hasPrefix(message), true, row)
            XCTAssertEqual(warnings.first?.strict, false, row)
            XCTAssertNil(warnings.first?.file, row)
        }
        XCTAssertEqual(try found(list("Text(row.name)\nHStack { Text(row.name).glass() }")).map { [$0.line, $0.column] }, [[8, 10]])
    }

    func testEveryKindOfLazyListCounts() throws {
        for view in [
            "ScrollView(.horizontal) { HList { for row in rows { Text(row.name).glass() } } }",
            "ScrollView { LazyGrid(columns: 3) { for row in rows { Text(row.name).glass() } } }",
            "ScrollView { List { if selected != \"\" { for row in rows { Text(row.name).glass() } } } }",
            "ScrollView { List { for group in rows { Text(group.name); for row in group.rows { Text(row.name).glass() } } } }",
            "component Rows(items) { for row in items { Text(row.name).glass() } }\nScrollView { List { Rows(rows); Rows(rows) } }",
        ] {
            XCTAssertEqual(try found(view).count, 1, view)
        }
    }

    func testARowThatShowsTheEffectNowAndThenIsNotReported() throws {
        for row in [
            "if row.id == selected { Text(row.name).glass() } else { Text(row.name) }",
            "ZStack { if row.id == selected { Rect().backdrop(blur: 20) }; Text(row.name) }",
            "Text(row.name).glass().opacity(row.id == selected ? 1 : 0)",
            "ZStack { Rect().glass() }.hidden(row.id != selected)",
            "Image(row.image).blur(row.locked ? 6 : 0)",
            "Text(row.name).backdrop(blur: row.id == selected ? 20 : 0)",
            "Text(row.name).colorEffect(\"shimmer\", \"white\", animated: row.id == selected)",
            "Text(row.name).sticky(row.header).glass()",
            "HStack { Text(row.name); for tag in row.tags { Text(tag).glass() } }",
            "Text(row.name).backdrop(blur: 20 * row.strength, tint: row.tint)",
            "Text(row.name).backdrop(tint: row.tint, blur: row.id == selected ? 0 : 20)",
            "Text(row.name).glass(radius: row.radius, look: row.look)",
            "Text(row.name).colorEffect(\"shimmer\", row.tint, animated: row.live && true)",
        ] {
            XCTAssertEqual(try found(list(row)).map(\.message), [], row)
        }
    }

    func testEffectsThatCostLittleAreNotReported() throws {
        for row in [
            "Text(row.name).background(.card).cornerRadius(12).shadow(6)",
            "Text(row.name).shadow(color: \"black\", radius: 3, y: 1, opacity: 0.08)",
            "Text(row.name).glass(radius: 9, look: \"baked\")",
            "Text(row.name).glass(radius: row.radius, look: \"baked\")",
            "Text(row.name).backdrop(material: \"menu\", tint: row.tint)",
            "Text(row.name).backdrop(material: row.material, blur: 20)",
            "Text(row.name).backdrop(material: \"variableBlur\", blur: 1, fade: \"bottom\")",
            "Text(row.name).colorEffect(\"tint\", \"accent\", 0.5)",
            "Image(row.image).layerEffect(\"identity\", passes: [[\"blur\": 6]])",
            "Text(row.name).blur(0).gradient(colors: [\"accent\", \"purple\"])",
        ] {
            XCTAssertEqual(try found(list(row)).map(\.message), [], row)
        }
    }

    func testShortListsAndViewsAroundTheListAreNotReported() throws {
        for view in [
            "ScrollView { List { for name in [\"Copy\", \"Pin\", \"Delete\"] { Text(name).glass() } } }",
            "ScrollView { List { for name in [\"Copy\", \"Pin\"] { Text(name).glass() }; for row in rows { Text(row.name) } } }",
            "ScrollView { List { for row in slice(rows, 0, 5) { Text(row.name).glass() } } }",
            "let tabs = [\"All\", \"Missed\"]\nScrollView { List { for tab in tabs { Text(tab).glass() } } }",
            "ScrollView { List { Text(\"Search\").glass(); for row in rows { Text(row.name) } } }",
            "ScrollView { List { for row in rows { Text(row.name) } } }.glass()",
            "ZStack { ScrollView { List { for row in rows { Text(row.name) } } }; Text(\"Edit\").glass() }",
        ] {
            XCTAssertEqual(try found(view).map(\.message), [], view)
        }
    }

    func testTheWarningNamesTheFileOfAModule() throws {
        var warnings: [CompileError] = []
        _ = try LoomCompiler.compile("""
        import "./row.loom"
        state rows = []
        ScrollView { List { for row in rows { Row(name: row.name) } } }
        """, modules: { _, _ in
            LoomModuleSource(id: "/modules/row.loom", text: "component Row(name) {\n    Text(name).glass()\n}")
        }, warnings: { warnings.append($0) })
        XCTAssertEqual(warnings.map(\.file), ["/modules/row.loom"])
        XCTAssertEqual(warnings.map(\.line), [2])
    }

    func testAPreludeComponentIsReportedWhereTheRowUsesIt() throws {
        var warnings: [CompileError] = []
        _ = try LoomCompiler.compile("""
        state rows = []
        ScrollView { List {
            for row in rows { VStack { Panel(name: row.name) } }
        } }
        """, prelude: "component Panel(name) { Frosted(name: name) }\ncomponent Frosted(name) { Text(name).glass() }", warnings: { warnings.append($0) })
        XCTAssertEqual(warnings.map(\.line), [3])
        XCTAssertEqual(warnings.map(\.column), [32])
        XCTAssertEqual(warnings.first?.message.hasPrefix("Panel has glass in every row of a List"), true)
        XCTAssertNil(warnings.first?.file)
    }
}
