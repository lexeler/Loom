import Foundation
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomDesktop
@testable import LoomRenderer

final class PreludeTests: XCTestCase {
    private func prelude(_ files: [String: String]) throws -> Prelude {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("families"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, text) in files { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
        return try Prelude(folder.appendingPathComponent("prelude.loom"))
    }

    private func text(_ core: String, family: String? = nil) throws -> String {
        try prelude(["prelude.loom": core].merging(family.map { ["families/bars.loom": $0] } ?? [:]) { $1 }).text
    }

    private func forwarded(_ contracts: String) throws -> String {
        try prelude(["prelude.loom": "", "families/bars.loom": "", "contracts.json": contracts]).text
    }

    private func declared(_ libraries: String) throws -> LoomLibraries {
        try prelude(["prelude.loom": "", "TelegramLibraries.json": libraries]).libraries
    }

    func testBarFadeIsWrittenOut() throws {
        let colors = try text("{{barFadeColors}}"), stops = try text("{{barFadeStops}}")
        XCTAssertTrue(colors.hasPrefix("[color(.background, opacity: 0.6), color(.background, opacity: 0.6), color(.background, opacity: 0.599"), colors)
        XCTAssertTrue(colors.hasSuffix(", color(.background, opacity: 0.0)]"), colors)
        XCTAssertEqual(colors.components(separatedBy: "color(.background, opacity: ").count, 35)
        XCTAssertTrue(stops.hasPrefix("[0.0, 0.4, 0.41875, 0.4375, "), stops)
        XCTAssertTrue(stops.hasSuffix(", 0.98125, 1.0]"), stops)
        XCTAssertEqual(stops.components(separatedBy: ", ").count, 34)
    }

    func testPlaceholdersAreFilledInWhereverTheyStand() throws {
        let colors = try text("{{barFadeColors}}"), stops = try text("{{barFadeStops}}")
        let bar = "component Bar() { VStack {}.gradient(colors: {{barFadeColors}}, angle: 90, stops: {{barFadeStops}}) }"
        let sources = [
            "", "{", "{{", "}}", "component Plain() { VStack { Text(\"{ {\") } }", bar, bar + "\r\n" + bar + "\n",
            "{{barFadeStops}}{{barFadeColors}}{{barFadeStops}}", "a {{barFadeColors}}", "{{barFadeStops}} b", "{{{barFadeColors}}}", "{{{{barFadeStops}}}}",
            "{{barFade}} {{barFadeColors} {{ barFadeStops }} {{BarFadeStops}} {{barFadeStops", "{{other}} {{barFadeColors}} {{other}}",
            "Привіт 👩‍👩‍👧 {{barFadeColors}} é e\u{301}{{barFadeStops}} 漢字 {{", String(repeating: "x{{barFadeStops}}\n", count: 300),
        ]
        for source in sources {
            let expected = source.replacingOccurrences(of: "{{barFadeColors}}", with: colors).replacingOccurrences(of: "{{barFadeStops}}", with: stops)
            XCTAssertEqual(Array(try text(source).utf8), Array(expected.utf8), source)
        }
    }

    func testPlaceholdersOfFamiliesAreFilledIn() throws {
        let stops = try text("{{barFadeStops}}")
        XCTAssertEqual(try text("component Core() { Text(\"{{barFadeStops}}\") }", family: "component Bars() { Text(\"{{barFadeStops}}\") }"),
                       "component Core() { Text(\"\(stops)\") }\n\n//@family bars\ncomponent Bars() { Text(\"\(stops)\") }")
    }

    func testContractsForwardHoweverTheyAreWritten() throws {
        let sources = [
            #"{"contracts":{"Pill":{"base":"Button","variant":"round","map":{"w":"width"},"content":true,"parameters":["w","title = \"\""]},"Button":{"component":"CoreButton"},"Plain":{}}}"#,
            "\u{feff}{ \"version\" : 1, \"contracts\" :\r\n\t{ \"Button\" : { \"component\" : \"CoreButton\", \"sample\" : [{}, [1.5e3], null] },"
                + " \"Pill\" : { \"parameters\" : [ \"w\", \"title = \\u0022\\u0022\" ], \"content\" : true, \"map\" : { \"w\" : \"width\" }, \"variant\" : \"r\\u006fund\", \"base\" : \"Button\", \"component\" : null } } }",
            #"{"contracts":{"Pill":{"base":"Button","base":"Other","variant":"round","map":{"w":"width"},"content":true,"parameters":["w","title = \"\""],"content":false},"Button":{"component":"CoreButton"}}}"#,
        ]
        for source in sources {
            XCTAssertEqual(try forwarded(source), "\ncomponent Pill(w, title = \"\") { CoreButton(width: w, title: title, variant: .round) { content } }\n\n//@family bars\n", source)
        }
        XCTAssertEqual(try forwarded(#"{"contracts":{"B":{"base":"C","parameters":[]},"A":{"base":"B","parameters":["x"]},"NoParameters":{"base":"C"}}}"#),
                       "\ncomponent A(x) { B(x: x) }\ncomponent B() { C() }\n\n//@family bars\n")
    }

    func testLibrariesAreDeclaredHoweverTheyAreWritten() throws {
        let open = LoomFunction("chat.open", ["id", "at"], parameterTypes: ["string", "int?"], optional: 1, kind: .action, access: .user, summary: "Opens \"it\"\n")
        let title = LoomFunction("chat.title", kind: .pure, access: .public, returnType: "string", summary: "")
        let sources = [
            #"[{"name":"chat","summary":"Chat","functions":[{"name":"open","summary":"Opens \"it\"\n","kind":"action","access":"user","parameters":["id","at"],"parameterTypes":["string","int?"],"optional":1},{"name":"chat.title","summary":"","kind":"pure","access":"public","returnType":"string"}]},{"name":"secret","summary":"","scope":"host","functions":[{"name":"open","summary":"","kind":"action","access":"user"}]}]"#,
            #"[ {"functions":[{"optional":1.0,"parameterTypes":["string","int?"],"parameters":["id","at"],"access":"user","kind":"action","summary":"Opens \u0022it\u0022\n","name":"open","rules":{"a":[1,{"b":null}]}},{"returnType":"string","access":"public","kind":"pure","summary":"","name":"chat.title","parameters":null,"optional":null}],"scope":null,"summary":"Chat","name":"chat","binding":7} ]"#,
        ]
        for source in sources {
            let libraries = try declared(source)
            XCTAssertEqual(libraries.function("chat.open", kind: .action), open, source)
            XCTAssertEqual(libraries.function("chat.title"), title, source)
            XCTAssertEqual(libraries.libraries["chat"]?.summary, "Chat", source)
            XCTAssertNil(libraries.function("secret.open", kind: .action), source)
        }
        XCTAssertThrowsError(try declared(#"[{"name":"chat","summary":"","functions":[{"name":"open","summary":"","kind":"verb","access":"user"}]}]"#)) {
            XCTAssertEqual("\($0)", "bad declaration open")
        }
    }

    private struct Contracts: Decodable {
        struct Link: Decodable {
            let base, variant, component: String?
            let map: [String: String]?
            let content: Bool?
            let parameters: [String]?
        }

        let contracts: [String: Link]
    }

    private struct Declaration: Decodable {
        struct Function: Decodable {
            let name, summary, kind, access: String
            let parameters, parameterTypes: [String]?
            let optional: Int?
            let returnType: String?
        }

        let name, summary: String
        let scope: String?
        let functions: [Function]
    }

    private func mistake(_ read: () throws -> some Any) -> String? {
        do {
            _ = try read()
            return nil
        } catch {
            return "\(error)".components(separatedBy: " UserInfo=")[0]
        }
    }

    private func assertSameMistake<T: Decodable>(_ type: T.Type, _ source: String, _ read: () throws -> some Any) {
        let expected = mistake { try JSONDecoder().decode(type, from: Data(source.utf8)) }
        XCTAssertNotNil(expected, source)
        XCTAssertEqual(mistake(read), expected, source)
    }

    func testMistakesInTheFilesAreNamedLikeTheDecoderNamesThem() {
        let contracts = [
            "", "{", "[]", "{}", "null", #"{"contracts":[]}"#, #"{"contracts":null}"#, #"{"contracts":{"A":[]}}"#, #"{"contracts":{"A":{"base":1}}}"#, #"{"contracts":{"A":{"content":"yes"}}}"#,
            #"{"contracts":{"A":{"content":1}}}"#, #"{"contracts":{"A":{"map":{"w":2}}}}"#, #"{"contracts":{"A":{"parameters":["w",null]}}}"#, #"{"contracts":{"A":{"parameters":"w"}}}"#,
            #"{"contracts":{"A":{"base":"\ud83d"}}}"#, "{\"contracts\":{\"A\":{\"base\":\"a\nb\"}}}", #"{"contracts":{"A":{"base":"B"}}} x"#,
        ]
        for source in contracts { assertSameMistake(Contracts.self, source) { try forwarded(source) } }
        let function = #""name":"open","summary":"","kind":"action","access":"user""#
        let libraries = [
            "", "{}", "[1]", "[{}]", #"[{"name":"a","summary":""}]"#, #"[{"name":"a","summary":"","functions":{}}]"#, #"[{"name":"a","summary":null,"functions":[]}]"#,
            #"[{"name":"a","summary":"","scope":1,"functions":[]}]"#, #"[{"name":"a","summary":"","functions":[{"name":"open"}]}]"#, "[{\"name\":\"a\",\"summary\":\"\",\"functions\":[{\(function),\"optional\":1.5}]}]",
            "[{\"name\":\"a\",\"summary\":\"\",\"functions\":[{\(function),\"optional\":\"1\"}]}]", "[{\"name\":\"a\",\"summary\":\"\",\"functions\":[{\(function),\"returnType\":[]}]}]",
            "[{\"name\":\"a\",\"summary\":\"\",\"functions\":[{\(function),\"parameters\":[1]}]}]", "[{\"name\":\"a\",\"summary\":\"\",\"functions\":[{\(function)}",
        ]
        for source in libraries { assertSameMistake([Declaration].self, source) { try declared(source) } }
    }

    func testScreensShareOnePreparedPreludeUntilItChanges() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("families"), withIntermediateDirectories: true)
        func write(_ name: String, _ text: String) throws -> URL {
            let file = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: file)
            return file
        }
        let core = try write("prelude.loom", "let gap = 4\nfunc double(x) = x * 2\ncomponent Title(text) { Text(text).padding(gap) }")
        _ = try write("families/bars.loom", "component Bar() { Title(text: \"bar\") }")
        _ = try write("families/cards.loom", "let inset = 9\ncomponent Card() { HStack { Bar(); Title(text: \"card\").padding(inset) } }")
        _ = try write("families/glows.loom", #"""
        shader glow """
        LOOM_FILL(glow) { return half4(half3(loom_arg(u, 0, 0.5)), 1); }
        """
        component Glow() { MetalView("glow", args: [0.25]).frame(width: 40, height: 40) }
        """#)
        let pages = ["bar": "Bar()", "card": "VStack { Card(); Bar() }", "core": "Title(text: str(double(gap)))", "glow": "Glow()", "plain": "Text(\"plain\")"]
        let files = try Dictionary(uniqueKeysWithValues: pages.map { ($0, try write($0 + ".loom", $1)) })
        let prelude = try Prelude.cached(core)
        for name in ["bar", "card", "core", "glow", "plain", "bar", "core", "glow"] {
            let page = try XCTUnwrap(files[name]), source = try XCTUnwrap(pages[name])
            XCTAssertEqual(try Screen.compile(page, prelude: prelude).encoded(), try LoomCompiler.compile(source, prelude: prelude.text).encoded(), name)
        }
        XCTAssertTrue(try Prelude.cached(core, refresh: true).source === prelude.source)
        let bar = try XCTUnwrap(files["bar"]), old = try Screen.compile(bar, prelude: prelude).encoded()

        _ = try write("families/bars.loom", "component Bar() { Title(text: ) }")
        let broken = try Prelude.cached(core, refresh: true)
        for _ in 0..<2 {
            XCTAssertThrowsError(try Screen.compile(bar, prelude: broken)) { XCTAssertEqual(($0 as? CompileError)?.line, 1) }
        }
        _ = try write("families/bars.loom", "component Bar() { Title(text: \"new\") }")
        let fixed = try Prelude.cached(core, refresh: true), new = try Screen.compile(bar, prelude: fixed).encoded()
        XCTAssertEqual(new, try LoomCompiler.compile("Bar()", prelude: fixed.text).encoded())
        XCTAssertNotEqual(new, old)
    }

    func testScreenWithoutAPreludeCompilesLikeItsSourceAlone() throws {
        let page = FileManager.default.temporaryDirectory.appendingPathComponent("page.loom"), prelude = try Prelude(nil)
        let source = "state count = 1\ncomponent Row(title) { Text(title).padding(4) }\nVStack { Row(title: \"a\"); Text(\"\\(count)\") }"
        XCTAssertEqual(try Screen.compile(page, prelude: prelude, source: source).encoded(), try LoomCompiler.compile(source).encoded())
        func problem(_ compile: () throws -> Document) -> String? {
            do { _ = try compile() } catch { return (error as? CompileError)?.description }
            return nil
        }
        for broken in ["VStack {\n    Row(title: \"a\")\n}", "VStack {\n    Text(\"a\"\n}", "Text(missing)"] {
            let alone = problem { try LoomCompiler.compile(broken) }
            XCTAssertNotNil(alone, broken)
            XCTAssertEqual(problem { try Screen.compile(page, prelude: prelude, source: broken) }, alone, broken)
        }
    }
}
