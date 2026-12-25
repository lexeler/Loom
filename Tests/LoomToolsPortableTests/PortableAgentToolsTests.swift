import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import LoomUI
import XCTest

final class PortableAgentToolsTests: XCTestCase {
    private let toolNames = ["loom_docs", "loom_strings", "loom_list_screens", "loom_read_screen", "loom_check", "loom_graph",
                             "loom_write_screen", "loom_edit_screen", "loom_revert_screen", "loom_history", "loom_undo", "loom_redo", "loom_goto",
                             "loom_read_components", "loom_write_components", "loom_revert_components"]
    private let home = "import shop\nstate count = 1\nVStack {\n    PriceTag(label: \"Tea\")\n    Text(l10n(\"Cart.Title\"))\n    Button(\"Buy\") { shop.buy(\"tea\") }\n}\n"

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loomc-tool-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    @discardableResult
    private func write(_ path: String, _ content: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
        return url
    }

    private func screenPath(_ id: String) -> String { "packages/Shop/Sources/ShopUI/Loom/\(id).loom" }

    private func makeRepository() throws -> URL {
        let repo = try makeDirectory()
        try write(screenPath("shop.home"), home, in: repo)
        try write(screenPath("shop.empty"), "Text(\"Nothing here\")\n", in: repo)
        try write("en.strings", "\"Cart.Title\" = \"Your cart\";\n\"Cart.Empty\" = \"Nothing here\";\n\"Cart.Total\" = \"Total\";\n", in: repo)
        try write("overrides/shop.empty.loom", "Text(\"Changed\")\n", in: repo)
        return repo
    }

    private var profile: LoomHostProfile {
        let shop = LoomLibrary(name: "shop", summary: "Shop helpers.", functions: [
            LoomFunction("buy", ["id"], kind: .action, access: .user, summary: "Buys an item."),
            LoomFunction("refund", ["id"], kind: .action, access: .app, summary: "Returns an item."),
        ])
        return LoomHostProfile(name: "Shop", prelude: { "component PriceTag(label) { Text(label) }\n" }, preludeDocs: { "# Shop prelude\n" },
                               docs: ["checkout": { "# Checkout guide\n\nShow the currency.\n" }],
                               libraries: { LoomLibraries.standard.merged(with: LoomLibraries([shop])) },
                               tooling: LoomHostTooling(stringsPath: "en.strings"))
    }

    private func run(_ arguments: [String], in repo: URL) -> LoomPortableCommandLine.Result {
        LoomPortableCommandLine.run(["loomc"] + arguments + ["--repo", ".", "--overrides", "overrides"], host: profile, currentDirectory: repo)
    }

    private func tool(_ name: String, _ json: String? = nil, in repo: URL, ok: Bool = true, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let result = run(["tool", name] + (json.map { [$0] } ?? []), in: repo)
        XCTAssertEqual(result.exitCode, ok ? 0 : 1, result.stdout, file: file, line: line)
        XCTAssertEqual(result.stderr, "", file: file, line: line)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any], file: file, line: line)
        XCTAssertEqual(object["ok"] as? Bool, ok, result.stdout, file: file, line: line)
        return object
    }

    private func failure(_ name: String, _ json: String, in repo: URL, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        try XCTUnwrap(tool(name, json, in: repo, ok: false, file: file, line: line)["error"] as? String, file: file, line: line)
    }

    private func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    func testToolsPrintsTheSchemasOfTheReadingTools() throws {
        let result = LoomPortableCommandLine.run(["loomc", "tools"], host: profile, currentDirectory: try makeDirectory())
        XCTAssertEqual(result.exitCode, 0, result.stderr)
        let schemas = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [[String: Any]])
        XCTAssertEqual(schemas.compactMap { $0["name"] as? String }, toolNames)
        XCTAssertTrue(try XCTUnwrap(schemas[0]["description"] as? String).hasSuffix("Host topics: checkout (Checkout guide)."))
        let input = try XCTUnwrap(schemas[3]["input_schema"] as? [String: Any])
        XCTAssertEqual(input["required"] as? [String], ["id"])
        XCTAssertEqual((input["properties"] as? [String: [String: String]])?["id"]?["type"], "string")
    }

    func testHelpAndUsageErrors() throws {
        let folder = try makeDirectory()
        let help = LoomPortableCommandLine.run(["loomc", "help"], currentDirectory: folder).stdout
        XCTAssertTrue(help.contains("loomc tools "))
        XCTAssertTrue(help.contains("loomc tool <name>"))
        for arguments in [["tool"], ["tools", "loom_docs"], ["tool", "loom_docs", "{}", "{}"]] {
            let result = LoomPortableCommandLine.run(["loomc"] + arguments, currentDirectory: folder)
            XCTAssertEqual(result.exitCode, 2)
            XCTAssertEqual(result.stdout, "")
            XCTAssertTrue(result.stderr.hasPrefix("usage:"))
        }
        let option = LoomPortableCommandLine.run(["loomc", "tool", "loom_docs", "--out", "x"], currentDirectory: folder)
        XCTAssertEqual(option.exitCode, 1)
        XCTAssertEqual(option.stderr, "unknown option --out for loomc tool\n")
    }

    func testUnknownToolAndMalformedArguments() throws {
        let repo = try makeRepository()
        XCTAssertEqual(try failure("loom_render", "{}", in: repo), "unknown tool loom_render; tools: " + toolNames.joined(separator: ", "))
        for arguments in ["{", "[]", "\"id\"", "{\"id\": }", ""] {
            XCTAssertEqual(try failure("loom_read_screen", arguments, in: repo), "arguments must be a JSON object")
        }
    }

    func testDocsListsTopicsAndUsesTheProfileAndTheme() throws {
        let repo = try makeRepository()
        let topics = try XCTUnwrap(tool("loom_docs", in: repo)["topics"] as? [String])
        XCTAssertTrue(Set(topics).isSuperset(of: ["start", "reference", "checkout"]))
        XCTAssertEqual(try tool("loom_docs", "{\"topic\": \"prelude\"}", in: repo)["text"] as? String, "# Shop prelude\n")
        XCTAssertEqual(try tool("loom_docs", "{\"topic\": \"checkout\"}", in: repo)["text"] as? String, "# Checkout guide\n\nShow the currency.\n")
        XCTAssertTrue(try XCTUnwrap(tool("loom_docs", "{\"topic\": \"Toggle\"}", in: repo)["text"] as? String).contains("Toggle"))
        XCTAssertTrue(try failure("loom_docs", "{\"topic\": \"no_such_topic_xyz\"}", in: repo).hasPrefix("nothing named no_such_topic_xyz in the docs"))

        let libraries = LoomPortableCommandLine.run(["loomc", "tool", "loom_docs", "{\"topic\": \"libraries 1\"}", "--overrides", "none"], host: profile, currentDirectory: repo)
        XCTAssertEqual(libraries.exitCode, 0, libraries.stdout)

        try write("overrides/theme/themes.json", "{\"order\": [\"Night\"], \"Night\": {\"colors\": {\"brandInk\": \"#102030\"}, \"fonts\": {\"brandTitle\": [20, \"bold\"]}, \"isDark\": true}}", in: repo)
        try write("overrides/theme/images/brandLogo.png", "", in: repo)
        var reference = ""
        for part in 1... {
            let result = run(["tool", "loom_docs", "{\"topic\": \"reference \(part)\"}"], in: repo)
            guard result.exitCode == 0, part <= 40 else { break }
            reference += result.stdout
        }
        for name in ["brandInk", "brandTitle", "brandLogo", "PriceTag"] { XCTAssertTrue(reference.contains(name), name) }
    }

    func testStringsRanksAndLimits() throws {
        let repo = try makeRepository()
        func keys(_ json: String) throws -> [String] {
            try XCTUnwrap(tool("loom_strings", json, in: repo)["strings"] as? [[String: String]]).compactMap { $0["key"] }
        }
        XCTAssertEqual(try keys("{\"query\": \"cart\"}"), ["Cart.Empty", "Cart.Title", "Cart.Total"])
        XCTAssertEqual(try keys("{\"query\": \"cart\", \"limit\": 1}"), ["Cart.Empty"])
        XCTAssertEqual(try keys("{\"query\": \"cart\", \"limit\": true}").count, 3)
        XCTAssertEqual(try keys("{\"query\": \"your cart\"}"), ["Cart.Title"])
        XCTAssertEqual(try keys("{\"query\": \"absent\"}"), [])
        for arguments in ["{}", "{\"query\": 7}", "{\"query\": \"\"}", "{\"query\": null}"] {
            XCTAssertEqual(try failure("loom_strings", arguments, in: repo), "missing query")
        }
    }

    func testListAndReadPreferTheOverride() throws {
        let repo = try makeRepository()
        let screens = try XCTUnwrap(tool("loom_list_screens", in: repo)["screens"] as? [[String: String]])
        XCTAssertEqual(screens, [["id": "shop.empty", "origin": "override"], ["id": "shop.home", "origin": "bundled"]])
        let read = try tool("loom_read_screen", "{\"id\": \"shop.home\"}", in: repo)
        XCTAssertEqual(read["source"] as? String, home)
        let contract = try XCTUnwrap(read["contract"] as? [[String: Any]])
        XCTAssertEqual(contract.map { $0["name"] as? String }, ["count"])
        XCTAssertEqual(contract.first?["initial"] as? Int, 1)
        XCTAssertEqual(try tool("loom_read_screen", "{\"id\": \"shop.empty\"}", in: repo)["source"] as? String, "Text(\"Changed\")\n")
        XCTAssertEqual(try failure("loom_read_screen", "{\"id\": \"shop.gone\"}", in: repo), "unknown screen shop.gone; see loom_list_screens")
        XCTAssertEqual(try failure("loom_read_screen", "{\"id\": 7}", in: repo), "missing id")

        let elsewhere = LoomPortableCommandLine.run(["loomc", "tool", "loom_list_screens", "--repo", "missing", "--overrides", "missing"], host: profile, currentDirectory: repo)
        XCTAssertEqual(elsewhere.exitCode, 0)
        XCTAssertFalse(elsewhere.stdout.contains("\"id\""))
    }

    func testCheckReportsErrorsContractsDiffsAndEdits() throws {
        let repo = try makeRepository()
        let fine = try tool("loom_check", try json(["source": home]), in: repo)
        XCTAssertNil(fine["errors"])
        XCTAssertEqual(fine["state"] as? [String], ["count"])
        XCTAssertGreaterThan(try XCTUnwrap(fine["nodes"] as? Int), 0)

        let broken = try tool("loom_check", try json(["source": "VStack {\n    Text(missing)\n}\n"]), in: repo)
        let error = try XCTUnwrap((broken["errors"] as? [[String: Any]])?.first)
        XCTAssertEqual(error["line"] as? Int, 2)
        XCTAssertEqual(error["text"] as? String, "    Text(missing)")

        let refused = try tool("loom_check", try json(["source": "import shop\nButton(\"No\") { shop.refund(\"tea\") }\n"]), in: repo)
        XCTAssertNotNil(refused["errors"])

        let contract = try tool("loom_check", try json(["source": "Text(\"Tea\")\n", "id": "shop.home"]), in: repo)
        XCTAssertEqual(contract["contract"] as? String, "missing state: count")
        XCTAssertTrue(try XCTUnwrap(contract["diff"] as? String).contains("+Text(\"Tea\")"))

        let edited = try tool("loom_check", try json(["id": "shop.home", "edits": [["old": "\"Tea\"", "new": "\"Coffee\""]]]), in: repo)
        XCTAssertNil(edited["errors"])
        XCTAssertTrue(try XCTUnwrap(edited["diff"] as? String).contains("+    PriceTag(label: \"Coffee\")"))
        XCTAssertEqual(try String(contentsOf: repo.appendingPathComponent(screenPath("shop.home")), encoding: .utf8), home)

        XCTAssertEqual(try failure("loom_check", "{\"source\": true}", in: repo), "missing source")
        XCTAssertEqual(try failure("loom_check", "{\"id\": \"shop.home\", \"edits\": \"x\"}", in: repo), "edits is a list of {\"old\": text, \"new\": text}")
        XCTAssertEqual(try failure("loom_check", "{\"id\": \"shop.home\", \"edits\": [{\"old\": \"absent\"}]}", in: repo),
                       "edit 1: old text is not in the screen; copy it exactly from loom_read_screen, including spaces")
        XCTAssertEqual(try failure("loom_check", try json(["source": "Text(\"Tea\")\n", "id": "shop.gone"]), in: repo), "no screen shop.gone")
    }

    func testGraphTellsNumbersFromBooleans() throws {
        let repo = try makeRepository()
        let screen = try tool("loom_graph", "{\"query\": \"shop.home\"}", in: repo)
        XCTAssertEqual(screen["components"] as? [String], ["PriceTag"])
        XCTAssertEqual(screen["actions"] as? [String], ["shop.buy"])
        let users = try tool("loom_graph", "{\"query\": \"PriceTag\"}", in: repo)
        XCTAssertEqual((users["users"] as? [[String: Any]])?.compactMap { $0["screen"] as? String }, ["shop.home"])
        XCTAssertEqual(users["scanned"] as? Int, 2)
        for (offset, scanned) in [("0", 2), ("1", 1), ("1.0", 1), ("1000000", 0)] {
            XCTAssertEqual(try tool("loom_graph", "{\"query\": \"PriceTag\", \"offset\": \(offset)}", in: repo)["scanned"] as? Int, scanned, offset)
        }
        for offset in ["true", "false", "1.5", "-1", "1000001", "\"1\"", "null", "[1]"] {
            XCTAssertEqual(try failure("loom_graph", "{\"query\": \"PriceTag\", \"offset\": \(offset)}", in: repo), "offset must be a whole number", offset)
        }
        XCTAssertEqual(try failure("loom_graph", "{\"query\": \"PriceTag\", \"limit\": true}", in: repo), "limit must be a whole number")
    }

    func testNumbersFromFoundationAreNotMistakenForBooleans() throws {
        let repo = try makeRepository()
        let tools = LoomReadingTools(reading: LoomReadingDirectoryHost(overrides: repo, root: nil, profile: profile, libraries: []))
        for value in [NSNumber(value: 0), NSNumber(value: 1), NSNumber(value: 1.0)] as [Any] + [0, 1, 1.0] {
            XCTAssertEqual(tools.call("loom_graph", ["query": "PriceTag", "offset": value])["ok"] as? Bool, true, "\(value)")
        }
        for value in [NSNumber(value: true), NSNumber(value: false)] as [Any] + [true, false] {
            XCTAssertEqual(tools.call("loom_graph", ["query": "PriceTag", "offset": value])["error"] as? String, "offset must be a whole number", "\(value)")
        }
    }

    func testErrorsAndTitlesReadWindowsLineEnds() throws {
        let repo = try makeRepository()
        let tools = LoomReadingTools(reading: LoomReadingDirectoryHost(overrides: repo, root: nil, profile: profile, libraries: []))
        let source = "state count = 1\r\nshop.buy(\"tea\")\r\nText(\"a\")\r\n"
        let errors = tools.compileErrors(LoomCompilation.Failure(message: "bad", line: 2, column: 1), source: source)["errors"] as? [[String: Any]]
        XCTAssertEqual((errors?.first?["text"] as? String).map { Array($0.utf8) }, Array("shop.buy(\"tea\")".utf8))
        XCTAssertEqual(LoomReadingTools.firstLine(mentioning: "shop.buy is not allowed", in: source), 2)

        let saved = LoomHostProfile.current
        LoomHostProfile.current = LoomHostProfile(name: "Shop", prelude: { "" }, docs: ["checkout": { "# Checkout guide\r\n\r\nShow the currency.\r\n" }], libraries: { .standard })
        defer { LoomHostProfile.current = saved }
        XCTAssertEqual(Array(LoomReadingTools.hostTopicsDescription.utf8), Array(" Host topics: checkout (Checkout guide).".utf8))
    }

    func testAModuleErrorQuotesOneLineOfAWindowsSource() throws {
        let folder = try makeDirectory()
        let screen = try write("news.loom", "import \"./row.loom\"\nVStack { Row() }\n", in: folder)
        try write("row.loom", "component Row() { Text(\"a\") }\n", in: folder)
        let savedCompile = LoomCompilation.compile, savedCompileWithModules = LoomCompilation.compileWithModules
        LoomCompilation.useCompiler { _ in nil }
        defer { (LoomCompilation.compile, LoomCompilation.compileWithModules) = (savedCompile, savedCompileWithModules) }
        let saved = LoomScreenResolver.sources
        let catalog = LoomSourceCatalog()
        catalog.update(screens: ["news": screen])
        LoomScreenResolver.sources = catalog
        defer { LoomScreenResolver.sources = saved }
        let host = LoomReadingDirectoryHost(overrides: folder.appendingPathComponent("overrides"), root: nil, profile: profile, libraries: [])
        let result = host.checkModule(id: "row", source: "component Line() {\r\n    Text(\"a\")\r\n}\r\n")
        let error = try XCTUnwrap((result["errors"] as? [[String: Any]])?.first)
        XCTAssertEqual(error["line"] as? Int, 2, "\(error)")
        XCTAssertEqual((error["text"] as? String).map { Array($0.utf8) }, Array("    Text(\"a\")".utf8), "\(error)")
    }

    func testScreenIdsCannotLeaveTheFolders() throws {
        let repo = try makeRepository()
        try write("secret.loom", "Text(\"secret\")\n", in: repo)
        try write("overrides/components.loom", "component Extra() { Text(\"extra\") }\n", in: repo)
        for id in ["../secret", "../../secret", "..", "/secret", "a/../../secret", "..\\secret", "components", repo.appendingPathComponent("secret").path] {
            XCTAssertEqual(try failure("loom_read_screen", try json(["id": id]), in: repo), "unknown screen \(id); see loom_list_screens")
            XCTAssertEqual(try failure("loom_check", try json(["id": id, "source": "Text(\"a\")"]), in: repo), "no screen \(id)")
        }
        let broken = try tool("loom_check", try json(["id": "../secret", "source": "Text("]), in: repo)
        XCTAssertNotNil(broken["errors"])
        XCTAssertNil(broken["diff"])
    }

    func testModulesCannotLeaveTheFolder() throws {
        let repo = try makeRepository()
        try write("packages/Shop/Sources/ShopUI/secret.loom", "component Secret() { Text(\"secret\") }\n", in: repo)
        try write(screenPath("shop.parts"), "component Part() { Text(\"part\") }\n", in: repo)
        func check(_ path: String) throws -> [String: Any] {
            let name = path.contains("secret") ? "Secret" : "Part"
            return try tool("loom_check", try json(["id": "shop.home", "source": "import \"\(path)\"\nstate count = 1\n\(name)()\n"]), in: repo)
        }
        XCTAssertNil(try check("./shop.parts.loom")["errors"])
        let escaped = try XCTUnwrap((check("../secret.loom")["errors"] as? [[String: Any]])?.first?["message"] as? String)
        XCTAssertTrue(escaped.contains("module path leaves the source directory"), escaped)
    }

    func testLinksAndSizesKeepTheLimitsOfTheScreenFolder() throws {
        #if os(Windows)
        throw XCTSkip("Creating symbolic links needs a privilege on Windows")
        #else
        let repo = try makeRepository()
        let outside = try write("outside/secret.loom", "Text(\"secret\")\n", in: makeDirectory())
        let module = try write("outside/parts.loom", "component Part() { Text(\"secret\") }\n", in: makeDirectory())
        let folder = repo.appendingPathComponent("packages/Shop/Sources/ShopUI/Loom")
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("shop.link.loom"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("shop.parts.loom"), withDestinationURL: module)
        XCTAssertEqual(try failure("loom_read_screen", "{\"id\": \"shop.link\"}", in: repo), "no screen shop.link")
        let source = "import \"./shop.parts.loom\"\nstate count = 1\nPart()\n"
        let imported = try tool("loom_check", try json(["id": "shop.home", "source": source]), in: repo)
        XCTAssertNotNil(imported["errors"])

        try write(screenPath("shop.large"), "Text(\"" + String(repeating: "a", count: 1 << 20) + "\")\n", in: repo)
        XCTAssertEqual(try failure("loom_read_screen", "{\"id\": \"shop.large\"}", in: repo), "no screen shop.large")
        #endif
    }

    func testScreensImportModulesFromALinkedOverridesFolder() throws {
        #if os(Windows)
        throw XCTSkip("Creating symbolic links needs a privilege on Windows")
        #else
        let repo = try makeRepository()
        let folder = try makeDirectory()
        try write("shop.parts.loom", "component Part() { Text(\"part\") }\n", in: folder)
        try FileManager.default.removeItem(at: repo.appendingPathComponent("overrides"))
        try FileManager.default.createSymbolicLink(at: repo.appendingPathComponent("overrides"), withDestinationURL: folder)
        let source = "import \"./shop.parts.loom\"\nstate count = 1\nPart()\n"
        let checked = try tool("loom_check", try json(["id": "shop.home", "source": source]), in: repo)
        XCTAssertNil(checked["errors"], "\(checked)")
        XCTAssertNotNil(checked["nodes"])
        #endif
    }

    func testDocsSearchFindsLibrariesFromTheCommandLine() throws {
        let repo = try makeRepository()
        let manifest = """
        {"name": "parcel", "summary": "Parcel tracking", "functions": [
          {"name": "parcel.track", "parameters": ["code"], "optional": 0, "kind": "action", "access": "public", "summary": "Follows a zeppelin shipment."}
        ]}
        """
        try write("parcel.json", manifest, in: repo)
        LoomDocs.repositoryRoot = nil
        defer { LoomDocs.repositoryRoot = nil }
        let result = run(["tool", "loom_docs", "{\"topic\": \"search zeppelin shipment\"}", "--library", "parcel.json"], in: repo)
        XCTAssertEqual(result.exitCode, 0, result.stderr)
        XCTAssertTrue(result.stdout.contains("parcel.track"), result.stdout)
    }

    func testToolsRestoreTheCompilerOfTheProcess() throws {
        let previous = (LoomCompilation.compile, LoomCompilation.compileWithModules)
        defer { (LoomCompilation.compile, LoomCompilation.compileWithModules) = previous }
        LoomCompilation.compile = { _, _, _, _ in throw LoomCompilation.Failure(message: "previous compiler") }
        LoomCompilation.compileWithModules = nil
        XCTAssertNotNil(try tool("loom_check", "{\"source\": \"Text(\\\"a\\\")\"}", in: makeRepository())["nodes"])
        XCTAssertNil(LoomCompilation.compileWithModules)
        XCTAssertThrowsError(try LoomCompilation.compile("", nil, nil, .app)) { XCTAssertEqual("\($0)", "previous compiler") }
    }
}
