import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class PortableCommandLineTests: XCTestCase {
    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loomc-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func sampleProfile() -> LoomHostProfile {
        let library = LoomLibrary(name: "shop", summary: "Sample shop helpers.", functions: [
            LoomFunction("price", ["item", "currency"], parameterTypes: ["string", "string?"], optional: 1, returnType: "string", example: "shop.price(\"tea\")", summary: "Formats a price."),
            LoomFunction("buy", ["item"], kind: .action, access: .user, permission: "shop.buy", summary: "Buys an item."),
            LoomFunction("stock", kind: .source, access: .app, summary: "Current stock."),
            LoomFunction("search", ["query"], kind: .async, summary: "Searches catalog."),
        ])
        return LoomHostProfile(
            name: "Shop",
            prelude: { "component PriceBadge(item) { Text(shop.price(item)) }\n" },
            preludeDocs: { "# Shop prelude\n\nUse `PriceBadge(item)` for prices.\n" },
            docs: ["shopguide": { "# Shop guide\n\n## Checkout\n\nAlways show the currency.\n" }],
            libraries: { LoomLibraries.standard.merged(with: LoomLibraries([library])) }
        )
    }

    private let button = #"component Action(h = 32) { Text("Open").frame(height: h).id("press").accessibility(role: "button").onTap { emit("open") } }"#
    private let catalog = #"""
    {
      "Action": {"family":"test","version":1,"summary":"","parameters":["h = 32"],"sample":"","variants":["h: 48"],
                 "ids":["press"],"roles":["button"],"events":{"open":[0]},"sizes":{"press":{"height":"h"}}},
      "Missing": {"family":"test","version":1,"summary":"","parameters":[],"sample":""}
    }
    """#

    private func contracts(_ args: [String], in folder: URL, exit: Int32, line: UInt = #line) throws -> [String: Any] {
        let result = LoomPortableCommandLine.run(["loomc", "contract-test", "--json"] + args, currentDirectory: folder)
        XCTAssertEqual(result.exitCode, exit, result.stdout + result.stderr, line: line)
        XCTAssertTrue(result.stderr.isEmpty, result.stderr, line: line)
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(report["ok"] as? Bool, exit == 0, line: line)
        return report
    }

    func testContractCatalogAndComponentSelection() throws {
        let folder = try makeDirectory()
        try catalog.write(to: folder.appendingPathComponent("catalog.json"), atomically: true, encoding: .utf8)
        try button.write(to: folder.appendingPathComponent("skin.loom"), atomically: true, encoding: .utf8)
        let args = ["--contracts", "catalog.json", "--prelude", "skin.loom"]
        let selected = try contracts(args + ["Action"], in: folder, exit: 0)
        XCTAssertEqual(selected["checked"] as? Int, 1)
        XCTAssertEqual(selected["events"] as? Int, 1)
        let all = try contracts(args, in: folder, exit: 1)
        XCTAssertEqual(all["checked"] as? Int, 2)
        XCTAssertEqual((all["failures"] as? [String: [String]])?.keys.sorted(), ["Missing"])
        let broken = #"component Action(h = 32) { Text("Open").frame(height: 32).id("press") }"#
        try broken.write(to: folder.appendingPathComponent("skin.loom"), atomically: true, encoding: .utf8)
        let result = try contracts(args + ["Action"], in: folder, exit: 1)
        let failures = try XCTUnwrap((result["failures"] as? [String: [String]])?["Action"])
        XCTAssertTrue(failures.contains("missing role button"))
        XCTAssertTrue(failures.contains("event missing open"))
        XCTAssertTrue(failures.contains { $0.contains("measured") && $0.contains("48") })
    }

    func testExportedProfileKeepsContractAndReferenceWhenOverridingPrelude() throws {
        let folder = try makeDirectory()
        let silent = #"component Action(h = 32) { Text("Open").frame(height: h).id("press").accessibility(role: "button") }"#
        var host = LoomHostProfile(name: "Sample", prelude: { silent }, libraries: { .standard })
        host.referencePrelude = { silent }
        host.previewContracts = try JSONDecoder().decode([String: LoomComponentContract].self, from: Data(catalog.utf8))
        host.previewContracts["Action"]?.name = "Action"
        host.previewContracts["Missing"] = nil
        try button.write(to: folder.appendingPathComponent("active.loom"), atomically: true, encoding: .utf8)
        let export = LoomPortableCommandLine.run(["loomc", "export-profile", "host", "--prelude", "active.loom"], host: host, currentDirectory: folder)
        XCTAssertEqual(export.exitCode, 0, export.stderr)
        let loaded = try LoomHostProfileFile.load(folder.appendingPathComponent("host"))
        XCTAssertEqual(loaded.previewContracts, host.previewContracts)
        XCTAssertEqual(loaded.contractNames, ["Action"])
        XCTAssertEqual(loaded.referencePrelude?(), silent)
        let args = ["--profile", "host"]
        let active = try contracts(args, in: folder, exit: 0)
        XCTAssertEqual(active["events"] as? Int, 1)
        try silent.write(to: folder.appendingPathComponent("silent.loom"), atomically: true, encoding: .utf8)
        let override = args + ["--prelude", "silent.loom"]
        let compared = try contracts(override, in: folder, exit: 0)
        XCTAssertEqual((compared["conditional"] as? [String: [String]])?["Action"], ["event missing open"])
        _ = try contracts(override + ["--reference", "active.loom"], in: folder, exit: 1)
    }

    func testVersionedContractRegistryUsesComponentAlias() throws {
        let folder = try makeDirectory()
        let url = folder.appendingPathComponent("registry.json")
        let registry = #"{"version":1,"contracts":{"Primary":{"component":"Action","family":"test","version":1,"summary":"","parameters":["h = 32"],"sample":"","events":{"open":[0]}}}}"#
        try registry.write(to: url, atomically: true, encoding: .utf8)
        try button.write(to: folder.appendingPathComponent("skin.loom"), atomically: true, encoding: .utf8)
        let args = ["Primary", "--contracts", "registry.json", "--prelude", "skin.loom"]
        let report = try contracts(args, in: folder, exit: 0)
        XCTAssertEqual(report["events"] as? Int, 1)
        for invalid in [#"{"version":2,"contracts":{}}"#, #"{"version":1,"contracts":{},"contracts":{}}"#] {
            try invalid.write(to: url, atomically: true, encoding: .utf8)
            let result = try contracts(args, in: folder, exit: 1)
            XCTAssertNotNil(result["error"])
        }
    }

    func testContractInputErrorsAreReportedAsJSON() throws {
        let folder = try makeDirectory()
        try catalog.write(to: folder.appendingPathComponent("catalog.json"), atomically: true, encoding: .utf8)
        for args in [[], ["--contracts"], ["--bad"], ["a", "b"], ["--contracts", "catalog.json", "Unknown"],
                     ["--profile", "no-profile"], ["--contracts", "catalog.json", "--contracts", "catalog.json"]] {
            let result = try contracts(args, in: folder, exit: 1)
            XCTAssertNotNil(result["error"] as? String, "\(args)")
        }
        for key in ["contracts", "referencePrelude"] {
            let json = #"{"name":"test","libraries":[],"\#(key)":"../outside"}"#
            try json.write(to: folder.appendingPathComponent("profile.json"), atomically: true, encoding: .utf8)
            let result = try contracts(["--profile", "."], in: folder, exit: 1)
            XCTAssertTrue((result["error"] as? String)?.contains("outside the profile") == true, "\(result)")
        }
    }

    func testHelpAndMissingArguments() {
        for flag in ["help", "--help", "-h"] {
            let result = LoomPortableCommandLine.run(["loomc", flag])
            XCTAssertEqual(result.exitCode, 0)
            XCTAssertTrue(result.stdout.contains("export-profile"))
            XCTAssertTrue(result.stdout.contains("docs"))
            XCTAssertTrue(result.stderr.isEmpty)
        }
        let missing = LoomPortableCommandLine.run(["loomc"])
        XCTAssertEqual(missing.exitCode, 2)
        XCTAssertTrue(missing.stderr.contains("usage:"))
        XCTAssertTrue(missing.stdout.isEmpty)
    }

    func testNewScaffoldCreatesCompilableScreenAndRejectsBadUsage() throws {
        let folder = try makeDirectory()
        let badUsage = LoomPortableCommandLine.run(["loomc", "new"], currentDirectory: folder)
        XCTAssertEqual(badUsage.exitCode, 2)
        XCTAssertTrue(badUsage.stderr.contains("Usage:"))

        let created = LoomPortableCommandLine.run(["loomc", "new", "screen", "screens/demo.card"], currentDirectory: folder)
        XCTAssertEqual(created.exitCode, 0, created.stderr)
        XCTAssertTrue(created.stdout.contains("Created"))
        let loomFile = folder.appendingPathComponent("screens/demo.card.loom")
        XCTAssertTrue(FileManager.default.fileExists(atPath: loomFile.path))

        let duplicate = LoomPortableCommandLine.run(["loomc", "new", "screen", "screens/demo.card"], currentDirectory: folder)
        XCTAssertEqual(duplicate.exitCode, 1)
        XCTAssertTrue(duplicate.stderr.contains("already exists"))
    }

    func testShadersTurnsMetalFunctionsIntoBlocksOfADocument() throws {
        let folder = try makeDirectory()
        let metal = """
        #include "LoomShaderHeader.metal"
        // C:\\new \\(x) \\u{41}
        static float half_of(float x) { return x * 0.5; }
        LOOM_FILL(good) { return half4(half_of(position.x)); }
        LOOM_FILL(bad) { while (true) {} return half4(0); }
        """
        try Data(metal.utf8).write(to: folder.appendingPathComponent("card.metal"))
        func run(_ words: String...) -> LoomPortableCommandLine.Result {
            LoomPortableCommandLine.run(["loomc", "shaders"] + words, currentDirectory: folder)
        }
        let all = run("card.metal")
        XCTAssertEqual(all.exitCode, 1)
        XCTAssertTrue(all.stderr.contains("good: converted, with half_of\n"), all.stderr)
        XCTAssertTrue(all.stderr.contains("bad: not converted. card.metal:5: "), all.stderr)
        XCTAssertFalse(all.stdout.contains("bad"))
        let good = run("card.metal", "good", "-o", "good.loom")
        XCTAssertEqual(good.exitCode, 0, good.stderr)
        XCTAssertEqual(good.stdout, "")
        let block = try String(contentsOf: folder.appendingPathComponent("good.loom"), encoding: .utf8)
        XCTAssertEqual(block, all.stdout)
        XCTAssertTrue(block.contains("C:\\new \\(x) \\u{41}"), block)
        let document = try LoomCompiler.compile(block + "MetalView(\"good\").frame(width: 9, height: 9)\n", trust: .untrusted)
        XCTAssertEqual(LoomShaderCode.shaders(in: document.meta).map(\.name), ["good"])
        XCTAssertEqual(run("card.metal", "bad", "-o", "bad.loom").exitCode, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("bad.loom").path))
        let json = run("card.metal", "--json")
        let records = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.stdout.utf8)) as? [String: [[String: Any]]])["shaders"]
        XCTAssertEqual(records?.map { $0["name"] as? String }, ["good", "bad"])
        XCTAssertEqual((records?.last?["problem"] as? [String: Any])?["line"] as? Int, 5)
        XCTAssertEqual(run("card.metal", "other").stderr, "card.metal: no shader other; it has good, bad\n")
        try Data("LOOM_FILL(one) { return half4(1); }\nkernel void two() {}\n".utf8).write(to: folder.appendingPathComponent("mixed.metal"))
        XCTAssertEqual(run("mixed.metal").exitCode, 0)
        XCTAssertEqual(run("mixed.metal", "two").exitCode, 1)
        try Data("kernel void two() {}\n".utf8).write(to: folder.appendingPathComponent("plain.metal"))
        XCTAssertEqual(run("plain.metal").exitCode, 1)
        XCTAssertEqual(run().exitCode, 2)
        XCTAssertEqual(run("card.metal", "-o").exitCode, 2)
        XCTAssertEqual(run("none.metal").exitCode, 1)
    }

    private func json(_ arguments: [String], exitCode: Int32, in folder: URL) throws -> [String: Any] {
        let result = LoomPortableCommandLine.run(["loomc"] + arguments, currentDirectory: folder)
        XCTAssertEqual(result.exitCode, exitCode, result.stdout + result.stderr)
        XCTAssertEqual(result.stderr, "")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any], result.stdout)
    }

    func testNewReportsItsFilesAsJSON() throws {
        let folder = try makeDirectory()
        for (arguments, name) in [(["new", "screen", "demo", "--json"], "demo"), (["new", "--json", "screen"], "example.screen")] {
            let created = try json(arguments, exitCode: 0, in: folder)
            XCTAssertEqual(Set(created.keys), ["ok", "files"])
            XCTAssertEqual(created["ok"] as? Bool, true)
            let files = try XCTUnwrap(created["files"] as? [String])
            XCTAssertEqual(files.map { URL(fileURLWithPath: $0).lastPathComponent }, ["\(name).loom", "\(name).test.loom", "\(name).mock.json"])
            XCTAssertTrue(files.allSatisfy(FileManager.default.fileExists))
        }
        for (arguments, message) in [(["new", "screen", "demo", "--json"], "already exists"), (["new", "--json"], "wrong number of arguments")] {
            let failed = try json(arguments, exitCode: 1, in: folder)
            XCTAssertEqual(Set(failed.keys), ["ok", "error"])
            XCTAssertEqual(failed["ok"] as? Bool, false)
            XCTAssertEqual((failed["error"] as? String)?.contains(message), true, "\(failed)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 6)
    }

    func testDocsAnswerInJSON() throws {
        let folder = try makeDirectory()
        let list = try json(["docs", "--json"], exitCode: 0, in: folder)
        XCTAssertEqual(Set(list.keys), ["ok", "topics"])
        XCTAssertEqual(list["ok"] as? Bool, true)
        XCTAssertEqual((list["topics"] as? [String])?.contains("start"), true)

        let entry = try json(["docs", "search", "sticky", "--json"], exitCode: 0, in: folder)
        XCTAssertEqual(Set(entry.keys), ["ok", "topic", "text"])
        XCTAssertEqual(entry["ok"] as? Bool, true)
        XCTAssertEqual(entry["topic"] as? String, "search sticky")
        XCTAssertEqual((entry["text"] as? String)?.contains("sticky"), true)

        for arguments in [["docs", "definitely_not_a_real_loom_topic_xyz", "--json"], ["docs", "start", "--profile", "missing", "--json"]] {
            let failed = try json(arguments, exitCode: 1, in: folder)
            XCTAssertEqual(Set(failed.keys), ["ok", "error"])
            XCTAssertEqual(failed["ok"] as? Bool, false)
        }
    }

    func testCompilingCannotReplaceItsSourceWithBytecode() throws {
        let folder = try makeDirectory()
        let input = folder.appendingPathComponent("screen.loom")
        let bytes = Data(#"Text("Only copy")"#.utf8)
        for output in ["screen.loom", "./screen.loom"] {
            try bytes.write(to: input)
            let result = LoomPortableCommandLine.run(["loomc", "screen.loom", "-o", output], currentDirectory: folder)
            XCTAssertEqual(result.exitCode, 2)
            XCTAssertTrue(result.stderr.contains("overwrite"))
            XCTAssertEqual(try Data(contentsOf: input), bytes)
        }
        let output = folder.appendingPathComponent("screen.loomb")
        try bytes.write(to: output)
        let compiled = LoomPortableCommandLine.run(["loomc", "screen.loom", "-o", output.path], currentDirectory: folder)
        XCTAssertEqual(compiled.exitCode, 0, compiled.stderr)
        XCTAssertNoThrow(try Document(data: Data(contentsOf: output)))
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    #if !os(Windows)
    func testCompilingCannotReplaceALinkedSource() throws {
        let folder = try makeDirectory()
        let input = folder.appendingPathComponent("screen.loom")
        let bytes = Data(#"Text("Only copy")"#.utf8)
        try bytes.write(to: input)
        let symlink = folder.appendingPathComponent("soft.loomb"), hardlink = folder.appendingPathComponent("hard.loomb")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: input)
        try FileManager.default.linkItem(at: input, to: hardlink)
        for link in [symlink, hardlink] {
            try bytes.write(to: input)
            let result = LoomPortableCommandLine.run(["loomc", "screen.loom", "-o", link.path], currentDirectory: folder)
            XCTAssertNotEqual(result.exitCode, 0)
            XCTAssertEqual(try Data(contentsOf: input), bytes)
        }
    }
    #endif

    func testFolderBuildDoesNotClearSourcesAsBuildProducts() throws {
        let bytes = Data(#"Text("Only copy")"#.utf8)
        for withCache in [false, true] {
            for relative in [".", "..", ".artwork", ".artwork/original.svg", "new/products"] {
                let folder = try makeDirectory()
                let source = folder.appendingPathComponent("Project/Screens", isDirectory: true)
                let input = source.appendingPathComponent("screen.loom")
                let assets = source.appendingPathComponent(".artwork", isDirectory: true)
                let original = assets.appendingPathComponent("original.svg")
                try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
                try bytes.write(to: input)
                try bytes.write(to: original)
                let overlap = source.appendingPathComponent(relative).standardizedFileURL
                var errors: [String] = []
                let build = LoomScreenBuild.buildFolder(source: source,
                    output: withCache ? folder.appendingPathComponent("Output") : overlap,
                    cache: withCache ? overlap : folder.appendingPathComponent("Cache"),
                    identity: "test", prelude: "", libraries: { .standard }, log: { errors.append($0) })
                XCTAssertFalse(build.ok)
                XCTAssertFalse(errors.isEmpty)
                XCTAssertEqual(try Data(contentsOf: input), bytes)
                XCTAssertEqual(try Data(contentsOf: original), bytes)
                if relative == "new/products" { XCTAssertFalse(FileManager.default.fileExists(atPath: overlap.path)) }
            }
        }
    }

    #if !os(Windows)
    func testFolderBuildRecognizesTheSourceThroughALink() throws {
        let root = try makeDirectory()
        let project = root.appendingPathComponent("Project", isDirectory: true)
        let sources = project.appendingPathComponent("Screens", isDirectory: true)
        let alias = root.appendingPathComponent("linked-project", isDirectory: true)
        let screen = sources.appendingPathComponent("screen.loom")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: project)
        let bytes = Data(#"Text("Only copy")"#.utf8)
        try bytes.write(to: screen)
        let build = LoomScreenBuild.buildFolder(source: alias.appendingPathComponent("Screens"), output: project,
            cache: root.appendingPathComponent("Cache"), identity: "test", prelude: "", libraries: { .standard }, log: { _ in })
        XCTAssertFalse(build.ok)
        XCTAssertEqual(try Data(contentsOf: screen), bytes)
        let oldOutput = root.appendingPathComponent("Build", isDirectory: true)
        try FileManager.default.createDirectory(at: oldOutput, withIntermediateDirectories: false)
        let borrowedSource = oldOutput.appendingPathComponent("linked-sources", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: borrowedSource, withDestinationURL: sources)
        let throughOutput = LoomScreenBuild.buildFolder(source: borrowedSource, output: oldOutput,
            cache: root.appendingPathComponent("Cache"), identity: "test", prelude: "", libraries: { .standard }, log: { _ in })
        XCTAssertFalse(throughOutput.ok)
        XCTAssertEqual(try Data(contentsOf: borrowedSource.appendingPathComponent("screen.loom")), bytes)
    }
    #endif

    func testCompileDumpOutputAndSkipModules() throws {
        let folder = try makeDirectory()
        let screen = folder.appendingPathComponent("hello.loom")
        let binary = folder.appendingPathComponent("hello.loomb")
        try Data("state count = 1\nVStack { Text(\"Hi\") }.id(\"root\")\n".utf8).write(to: screen)

        let compiled = LoomPortableCommandLine.run(["loomc", "hello.loom", "-o", "hello.loomb", "--dump"], currentDirectory: folder)
        XCTAssertEqual(compiled.exitCode, 0, compiled.stderr)
        XCTAssertTrue(compiled.stdout.contains("state[0] count = 1"))
        XCTAssertTrue(compiled.stdout.contains("hello.loom:"))
        let bytes = try Data(contentsOf: binary)
        let decoded = try Document(data: bytes, limits: .bundled)
        XCTAssertEqual(decoded.state.map(\.name), ["count"])

        let badOutput = LoomPortableCommandLine.run(["loomc", "hello.loom", "-o", "-bad"], currentDirectory: folder)
        XCTAssertEqual(badOutput.exitCode, 2)
        XCTAssertTrue(badOutput.stderr.contains("-o requires exactly one output path"))

        let duplicateOutput = LoomPortableCommandLine.run(["loomc", "hello.loom", "-o", "a.loomb", "-o", "b.loomb"], currentDirectory: folder)
        XCTAssertEqual(duplicateOutput.exitCode, 2)

        let moduleFile = folder.appendingPathComponent("helpers.loom")
        try Data("component Badge(label) { Text(label) }\n".utf8).write(to: moduleFile)
        let withoutSkip = LoomPortableCommandLine.run(["loomc", "helpers.loom"], currentDirectory: folder)
        XCTAssertEqual(withoutSkip.exitCode, 1)
        let withSkip = LoomPortableCommandLine.run(["loomc", "helpers.loom", "--skip-modules"], currentDirectory: folder)
        XCTAssertEqual(withSkip.exitCode, 0, withSkip.stderr)
        XCTAssertEqual(withSkip.stdout, "helpers.loom: module\n")

        let broken = folder.appendingPathComponent("broken.loom")
        try Data("VStack { Text( }\n".utf8).write(to: broken)
        let failure = LoomPortableCommandLine.run(["loomc", "broken.loom"], currentDirectory: folder)
        XCTAssertEqual(failure.exitCode, 1)
        XCTAssertTrue(failure.stderr.contains("broken.loom:"))
    }

    func testExportProfileAndCompileWithProfilePreludeAndLibraryManifest() throws {
        let folder = try makeDirectory()
        let profile = sampleProfile()
        let exported = LoomPortableCommandLine.run(["loomc", "export-profile", "host-profile"], host: profile, currentDirectory: folder)
        XCTAssertEqual(exported.exitCode, 0, exported.stderr)
        XCTAssertEqual(exported.stdout, "host-profile: Shop profile\n")

        let profileDir = folder.appendingPathComponent("host-profile")
        let loaded = try LoomHostProfileFile.load(profileDir)
        XCTAssertEqual(loaded.name, "Shop")
        XCTAssertEqual(loaded.prelude, profile.prelude)
        XCTAssertEqual(loaded.preludeDocs, profile.preludeDocs)
        XCTAssertEqual(loaded.doc("shopguide"), profile.doc("shopguide"))
        XCTAssertEqual(loaded.libraries().libraries["shop"], profile.libraries().libraries["shop"])

        let screen = folder.appendingPathComponent("cart.loom")
        try Data("import shop\nVStack { PriceBadge(item: \"tea\")\nButton(\"Buy\") { shop.buy(\"tea\") } }\n".utf8).write(to: screen)

        let withProfile = LoomPortableCommandLine.run(["loomc", "cart.loom", "--profile", "host-profile", "-o", "cart.loomb"], currentDirectory: folder)
        XCTAssertEqual(withProfile.exitCode, 0, withProfile.stderr)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("cart.loomb").path))

        let withExplicitFlags = LoomPortableCommandLine.run(
            ["loomc", "cart.loom", "--prelude", "host-profile/prelude.loom", "--library", "host-profile/libraries/shop.json"],
            currentDirectory: folder
        )
        XCTAssertEqual(withExplicitFlags.exitCode, 0, withExplicitFlags.stderr)
    }

    func testProfileValidationRejectsEscapesInvalidUTF8AndDuplicateKeys() throws {
        let folder = try makeDirectory()
        let profileFile = folder.appendingPathComponent(LoomHostProfileFile.fileName)

        for escaped in ["../outside.json", "/etc/passwd", "\\outside.json", "C:\\outside.json"] {
            let escapedJSON = escaped.replacingOccurrences(of: "\\", with: "\\\\")
            try Data("{\"name\":\"Escape\",\"libraries\":[\"\(escapedJSON)\"]}".utf8).write(to: profileFile)
            XCTAssertThrowsError(try LoomHostProfileFile.load(folder), escaped)
        }

        var invalidUTF8 = Data(#"{"name":"Shop","libraries":[]}"#.utf8)
        invalidUTF8[10] = 0xff
        try invalidUTF8.write(to: profileFile)
        XCTAssertThrowsError(try LoomHostProfileFile.load(folder))

        try Data(#"{"name":"A","name":"B","libraries":[]}"#.utf8).write(to: profileFile)
        XCTAssertThrowsError(try LoomHostProfileFile.load(folder))
    }

    func testDocsListsTopicsSearchesAndReadsProfileDocs() throws {
        let folder = try makeDirectory()
        let list = LoomPortableCommandLine.run(["loomc", "docs"], currentDirectory: folder)
        XCTAssertEqual(list.exitCode, 0, list.stderr)
        XCTAssertTrue(list.stdout.hasPrefix("topics: "))
        XCTAssertTrue(list.stdout.contains("start"))

        let start = LoomPortableCommandLine.run(["loomc", "docs", "start"], currentDirectory: folder)
        XCTAssertEqual(start.exitCode, 0, start.stderr)
        XCTAssertFalse(start.stdout.isEmpty)

        let noPrelude = LoomPortableCommandLine.run(["loomc", "docs", "prelude"], host: .engine, currentDirectory: folder)
        XCTAssertEqual(noPrelude.exitCode, 0, noPrelude.stderr)
        XCTAssertTrue(noPrelude.stdout.contains("No host profile is loaded"))

        let symbol = LoomPortableCommandLine.run(["loomc", "docs", "Toggle"], currentDirectory: folder)
        XCTAssertEqual(symbol.exitCode, 0, symbol.stderr)
        XCTAssertTrue(symbol.stdout.contains("Toggle"))

        let search = LoomPortableCommandLine.run(["loomc", "docs", "search", "sticky"], currentDirectory: folder)
        XCTAssertEqual(search.exitCode, 0, search.stderr)
        XCTAssertFalse(search.stdout.isEmpty)

        let missing = LoomPortableCommandLine.run(["loomc", "docs", "definitely_not_a_real_loom_topic_xyz"], currentDirectory: folder)
        XCTAssertEqual(missing.exitCode, 1)
        XCTAssertTrue(missing.stderr.contains("nothing named"))

        _ = LoomPortableCommandLine.run(["loomc", "export-profile", "shop"], host: sampleProfile(), currentDirectory: folder)
        let customPrelude = LoomPortableCommandLine.run(["loomc", "docs", "prelude", "--profile", "shop"], currentDirectory: folder)
        XCTAssertEqual(customPrelude.exitCode, 0, customPrelude.stderr)
        XCTAssertTrue(customPrelude.stdout.contains("PriceBadge"))

        let customLibraries = LoomPortableCommandLine.run(["loomc", "docs", "libraries", "--profile", "shop"], currentDirectory: folder)
        XCTAssertEqual(customLibraries.exitCode, 0, customLibraries.stderr)
        XCTAssertTrue(customLibraries.stdout.contains("shop"))

        var librariesPages = customLibraries.stdout
        for part in 2...8 where !librariesPages.contains("shop.price") {
            let page = LoomPortableCommandLine.run(["loomc", "docs", "libraries", "\(part)", "--profile", "shop"], currentDirectory: folder)
            if page.exitCode == 0 { librariesPages += page.stdout }
        }
        XCTAssertTrue(librariesPages.contains("shop.price"))

        let customReference = LoomPortableCommandLine.run(["loomc", "docs", "reference", "--profile", "shop"], currentDirectory: folder)
        XCTAssertEqual(customReference.exitCode, 0, customReference.stderr)
        XCTAssertTrue(customReference.stdout.contains("Loom reference"))

        let customGuide = LoomPortableCommandLine.run(["loomc", "docs", "shopguide", "checkout", "--profile", "shop"], currentDirectory: folder)
        XCTAssertEqual(customGuide.exitCode, 0, customGuide.stderr)
        XCTAssertTrue(customGuide.stdout.contains("Always show the currency."))
    }
}
