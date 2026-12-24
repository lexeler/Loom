import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import LoomUI
import XCTest

final class PortableWritingToolsTests: XCTestCase {
    private let base = """
    state on = false
    VStack {
        Text("title")
        Text("one")
        Text("two")
        Text("three")
        Text("four")
        Toggle(value: on)
    }

    """
    private var repo = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        repo = FileManager.default.temporaryDirectory.appendingPathComponent("loomc-write-\(UUID().uuidString)", isDirectory: true)
        let screens = repo.appendingPathComponent("packages/Shop/Sources/ShopUI/Loom")
        try FileManager.default.createDirectory(at: screens, withIntermediateDirectories: true)
        try Data(base.utf8).write(to: screens.appendingPathComponent("shop.home.loom"))
        try Data("Text(\"Other\")\n".utf8).write(to: screens.appendingPathComponent("shop.other.loom"))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: repo)
    }

    private var profile: LoomHostProfile {
        let shop = LoomLibrary(name: "shop", summary: "Shop helpers.", functions: [
            LoomFunction("refund", ["id"], kind: .action, access: .app, summary: "Returns an item."),
        ])
        return LoomHostProfile(name: "Shop", prelude: { "let pageInset = 16\ncomponent PriceTag(label) { Text(label) }\n" }, preludeDocs: { "" }, docs: [:],
                               libraries: { LoomLibraries.standard.merged(with: LoomLibraries([shop])) }, tooling: LoomHostTooling())
    }

    private var overrides: URL { repo.appendingPathComponent("overrides") }

    private func installed(_ id: String = "shop.home") -> String? {
        try? String(contentsOf: overrides.appendingPathComponent(id + ".loom"), encoding: .utf8)
    }

    @discardableResult
    private func tool(_ name: String, _ arguments: [String: Any], ok: Bool = true, line: UInt = #line) throws -> [String: Any] {
        let json = String(decoding: try JSONSerialization.data(withJSONObject: arguments), as: UTF8.self)
        let result = LoomPortableCommandLine.run(["loomc", "tool", name, json, "--repo", ".", "--overrides", "overrides"], host: profile, currentDirectory: repo)
        XCTAssertEqual(result.exitCode, ok ? 0 : 1, result.stdout + result.stderr, line: line)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any], line: line)
        XCTAssertEqual(object["ok"] as? Bool, ok, result.stdout, line: line)
        return object
    }

    @discardableResult
    private func edit(_ old: String, _ new: String, _ request: String = "", line: UInt = #line) throws -> [String: Any] {
        try tool("loom_edit_screen", ["id": "shop.home", "edits": [["old": old, "new": new]], "request": request], line: line)
    }

    func testUndoRedoAndOriginalWalkTheVersions() throws {
        let first = try edit("Text(\"title\")", "Text(\"Big title\")", "make the title bigger")
        XCTAssertEqual(first["version"] as? Int, 1)
        XCTAssertEqual(first["versions"] as? Int, 2)
        XCTAssertEqual(first["canUndo"] as? Bool, true)
        XCTAssertEqual(first["canRedo"] as? Bool, false)
        XCTAssertNotNil((first["transaction"] as? [String: Any])?["note"])
        XCTAssertNil((first["transaction"] as? [String: Any])?["passed"])
        XCTAssertEqual(try edit("Text(\"one\")", "Text(\"uno\")", "translate one")["version"] as? Int, 2)
        XCTAssertEqual(installed()?.contains("Text(\"uno\")"), true)

        let undo = try tool("loom_undo", ["id": "shop.home"])
        XCTAssertEqual(undo["version"] as? Int, 1)
        XCTAssertEqual(undo["canRedo"] as? Bool, true)
        XCTAssertEqual((undo["diff"] as? String)?.contains("-    Text(\"uno\")"), true)
        XCTAssertEqual(installed()?.contains("Text(\"one\")"), true)
        XCTAssertEqual(try tool("loom_redo", ["id": "shop.home"])["version"] as? Int, 2)

        let original = try tool("loom_revert_screen", ["id": "shop.home"])
        XCTAssertEqual(original["version"] as? Int, 0)
        XCTAssertEqual(original["canUndo"] as? Bool, false)
        XCTAssertNil(installed())
        XCTAssertEqual(try tool("loom_read_screen", ["id": "shop.home"])["source"] as? String, base)
        try tool("loom_undo", ["id": "shop.home"], ok: false)
        XCTAssertEqual(try tool("loom_redo", ["id": "shop.home", "steps": 2])["version"] as? Int, 2)
        XCTAssertEqual(try tool("loom_goto", ["id": "shop.home", "version": 1])["version"] as? Int, 1)
        try tool("loom_goto", ["id": "shop.home", "version": 9], ok: false)

        let history = try tool("loom_history", ["id": "shop.home"])
        XCTAssertEqual(history["current"] as? Int, 1)
        let versions = try XCTUnwrap(history["versions"] as? [[String: Any]])
        XCTAssertEqual(versions.map { $0["version"] as? Int }, [0, 1, 2])
        XCTAssertEqual(versions.map { $0["request"] as? String }, ["", "make the title bigger", "translate one"])
        XCTAssertEqual(versions[1]["summary"] as? String, "Changed 1 line")
    }

    func testANewChangeAfterUndoDropsTheRedoBranch() throws {
        try edit("Text(\"one\")", "Text(\"1\")", "a")
        try edit("Text(\"two\")", "Text(\"2\")", "b")
        try edit("Text(\"three\")", "Text(\"3\")", "c")
        XCTAssertEqual(try tool("loom_undo", ["id": "shop.home", "steps": 2])["version"] as? Int, 1)
        let branch = try edit("Text(\"four\")", "Text(\"4\")", "d")
        XCTAssertEqual(branch["version"] as? Int, 2)
        XCTAssertEqual(branch["canRedo"] as? Bool, false)
        let source = try XCTUnwrap(installed())
        XCTAssertTrue(source.contains("Text(\"1\")") && source.contains("Text(\"4\")") && !source.contains("Text(\"2\")"), source)
    }

    func testWhatDoesNotFitIsNotInstalled() throws {
        let broken = try tool("loom_write_screen", ["id": "shop.home", "source": "VStack {"])
        XCTAssertEqual(broken["installed"] as? Bool, false)
        XCTAssertNotNil(broken["errors"])
        let contract = try tool("loom_write_screen", ["id": "shop.home", "source": "Text(\"no state\")"])
        XCTAssertEqual(contract["installed"] as? Bool, false)
        XCTAssertNotNil(contract["contract"])
        let refund = try tool("loom_edit_screen", ["id": "shop.home", "edits": [["old": "state on", "new": "import shop\nstate on"], ["old": "    Text(\"one\")", "new": "    Button(\"x\") { shop.refund(\"1\") }"]]])
        XCTAssertEqual(refund["installed"] as? Bool, false)
        XCTAssertNotNil(refund["errors"])
        for id in ["../shop.home", "/etc/passwd", "shop.missing", "components", ""] {
            try tool("loom_write_screen", ["id": id, "source": base], ok: false)
        }
        try tool("loom_edit_screen", ["id": "shop.home", "edits": [["old": "Text(", "new": "Label("]]], ok: false)
        XCTAssertNil(installed())
        XCTAssertEqual((try tool("loom_history", ["id": "shop.home"])["versions"] as? [Any])?.count, 1)
    }

    func testDryRunLeavesNoFiles() throws {
        let report = try tool("loom_edit_screen", ["id": "shop.home", "edits": [["old": "one", "new": "uno"]], "dry_run": true])
        XCTAssertEqual(report["installed"] as? Bool, false)
        XCTAssertEqual((report["diff"] as? String)?.contains("uno"), true)
        XCTAssertEqual(try tool("loom_write_components", ["source": "let pageInset = 24\n", "dry_run": true])["written"] as? Bool, false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: overrides.path))
    }

    func testComponentsKeepTheirOwnHistory() throws {
        XCTAssertEqual(try tool("loom_write_components", ["source": "let pageInset = 24\n", "request": "wider"])["version"] as? Int, 1)
        let read = try tool("loom_read_components", [:])
        XCTAssertEqual(read["source"] as? String, "let pageInset = 24\n")
        XCTAssertEqual((read["constants"] as? [[String: String]])?.first, ["name": "pageInset", "value": "16", "user": "24"])
        try tool("loom_write_components", ["source": "component {"], ok: false)
        XCTAssertEqual(try tool("loom_undo", ["id": "components"])["version"] as? Int, 0)
        XCTAssertEqual(try tool("loom_read_components", [:])["source"] as? String, "")
        XCTAssertEqual(try tool("loom_redo", ["id": "components"])["version"] as? Int, 1)
        XCTAssertEqual(try tool("loom_revert_components", [:])["version"] as? Int, 0)
        XCTAssertNil(installed("components"))
    }

    func testAnEarlierOverrideBecomesTheFirstVersion() throws {
        try FileManager.default.createDirectory(at: overrides, withIntermediateDirectories: true)
        try Data(base.replacingOccurrences(of: "one", with: "uno").utf8).write(to: overrides.appendingPathComponent("shop.home.loom"))
        XCTAssertEqual(try edit("Text(\"two\")", "Text(\"due\")")["version"] as? Int, 2)
        try tool("loom_undo", ["id": "shop.home"])
        XCTAssertEqual(installed(), base.replacingOccurrences(of: "one", with: "uno"))
    }

    #if !os(Windows)
    func testChangesFromSeveralAgentsAllReachTheHistory() throws {
        try edit("Text(\"one\")", "Text(\"0\")")
        let previous = (LoomHostProfile.current, LoomCompilation.compile, LoomCompilation.compileWithModules)
        defer { (LoomHostProfile.current, LoomCompilation.compile, LoomCompilation.compileWithModules) = previous }
        LoomHostProfile.current = profile
        LoomCompilation.useCompiler { _ in nil }
        let hosts = (0..<8).map { _ in LoomLockingDirectoryHost(overrides: overrides, root: repo, profile: profile, libraries: []) }
        let failures = Failures()
        DispatchQueue.concurrentPerform(iterations: hosts.count) { index in
            let tools = LoomWritingTools(writing: hosts[index])
            for step in 0..<4 {
                let result = tools.call("loom_edit_screen", ["id": "shop.home", "edits": [["old": "    Text(\"four\")\n", "new": "    Text(\"four\")\n    Text(\"\(index)-\(step)\")\n"]]])
                if result["version"] == nil { failures.add("\(result)") }
            }
        }
        XCTAssertEqual(failures.all, [])
        let source = try XCTUnwrap(installed())
        for index in 0..<8 { for step in 0..<4 { XCTAssertTrue(source.contains("\"\(index)-\(step)\""), "\(index)-\(step)") } }
        XCTAssertEqual((try tool("loom_history", ["id": "shop.home"])["versions"] as? [Any])?.count, 34)
    }

    func testAWriterThatNeverFinishesIsReported() throws {
        try edit("Text(\"one\")", "Text(\"1\")")
        let holder = LoomLockingDirectoryHost(overrides: overrides, root: repo, profile: profile, libraries: [])
        let waiter = LoomLockingDirectoryHost(overrides: overrides, root: repo, profile: profile, libraries: [])
        waiter.patience = 0.1
        _ = try holder.exclusively {
            XCTAssertThrowsError(try waiter.exclusively { [:] }) { XCTAssertTrue("\($0)".contains("another change is being written")) }
            return [:]
        }
        XCTAssertNoThrow(try waiter.exclusively { [:] })
    }

    private final class Failures {
        private let lock = NSLock()
        private var items: [String] = []
        var all: [String] { lock.withLock { items } }
        func add(_ item: String) { lock.withLock { items.append(item) } }
    }
    #endif
}
