import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTools
@testable import LoomUI

final class OverrideAgentTests: XCTestCase {
    let key = Data((0..<32).map { UInt8($0 &* 5 &+ 1) })

    let v1 = """
    state on = false
    VStack {
        Text("title")
        Text("one")
        Text("two")
        Text("three")
        Text("four")
        Text("five")
        Toggle(value: on)
    }
    """

    override func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
        setVersioning(build: "100")
    }

    override func tearDown() {
        LoomScreenResolver.versioning = nil
        super.tearDown()
    }

    func setVersioning(build: String) {
        LoomScreenResolver.versioning = LoomOverrideVersioning(flavour: "beta", build: build, abi: String(repeating: "a", count: 64), revision: { 0 }, screen: { _ in "" })
    }

    func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-versions-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func mine(_ base: String) -> String { base.replacingOccurrences(of: "Text(\"title\")", with: "Text(\"my title\")") }

    func testAgentWriteReloadsWithBaselineImportsAndHonoursSignedSibling() throws {
        let dir = tempDir()
        let screens = tempDir()
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: screens)
        }
        let base = screens.appendingPathComponent("s.loom")
        let part = "import \"./label.loom\"\ncomponent Row { Text(label) }"
        let label = "let label = \"Baseline\""
        let source = "import \"./parts.loom\"\nstate count = 0\nRow()"
        try source.write(to: base, atomically: true, encoding: .utf8)
        try part.write(to: screens.appendingPathComponent("parts.loom"), atomically: true, encoding: .utf8)
        try label.write(to: screens.appendingPathComponent("label.loom"), atomically: true, encoding: .utf8)
        func host() -> LoomDirectoryHost {
            LoomDirectoryHost(bundled: { ["s": base] }, overrides: dir, renderDirectory: dir, prelude: nil,
                              context: { LoomUIContext(theme: .light, localize: { $0 }) },
                              signer: LoomOverrideSigner { [key] in key }, requireSignatures: true)
        }
        let edited = source.replacingOccurrences(of: "count = 0", with: "count = 1")
        let written = LoomAgentTools(host: host()).call("loom_write_screen", ["id": "s", "source": edited])
        XCTAssertEqual(written["ok"] as? Bool, true, "\(written)")
        let fresh = host()
        let bundled = try XCTUnwrap(fresh.bundledDocument(of: "s"))
        let origin = LoomScreenOrigin.override(dir.appendingPathComponent("s.loom"))
        XCTAssertEqual(fresh.resolver.resolve(id: "s", bundled: bundled).1, origin)
        let sibling = dir.appendingPathComponent("label.loom")
        XCTAssertFalse(FileManager.default.fileExists(atPath: sibling.path))
        let custom = Data("let label = \"Custom\"".utf8)
        try custom.write(to: sibling)
        guard case .rejectedOverride = fresh.resolver.resolve(id: "s", bundled: bundled).1 else {
            return XCTFail("an unsigned override module must fail validation")
        }
        let signature = try XCTUnwrap(fresh.resolver.signer?.signature(fileName: "label.loom", data: custom))
        try LoomOverrideSigner.encode(signature).write(to: LoomScreenResolver.signatureURL(sibling))
        let result = fresh.resolver.resolve(id: "s", bundled: bundled)
        XCTAssertEqual(result.1, origin)
        XCTAssertTrue(result.0.encoded().range(of: Data("Custom".utf8)) != nil)
    }

    func testAgentToolsRecordTheRequestAndReportVersions() throws {
        let dir = tempDir()
        let screens = tempDir()
        let base = screens.appendingPathComponent("s.loom")
        try v1.write(to: base, atomically: true, encoding: .utf8)
        let host = LoomDirectoryHost(bundled: { ["s": base] }, overrides: dir, renderDirectory: tempDir(), prelude: nil,
                                     context: { LoomUIContext(theme: .light, localize: { $0 }) }, signer: LoomOverrideSigner { [key] in key }, requireSignatures: true)
        let tools = LoomAgentTools(host: host)
        let written = tools.call("loom_write_screen", ["id": "s", "source": mine(v1), "request": "rename the title"])
        XCTAssertEqual(written["version"] as? Int, 1, "\(written)")
        let report = tools.call("loom_version", [:])
        XCTAssertEqual(report["flavour"] as? String, "beta")
        XCTAssertEqual(report["build"] as? String, "100")
        let changes = try XCTUnwrap(report["changes"] as? [[String: Any]])
        XCTAssertEqual(changes.first?["state"] as? String, "current")
        XCTAssertEqual(changes.first?["request"] as? String, "rename the title")
        XCTAssertEqual(changes.first?["shown"] as? Bool, true)
        XCTAssertEqual(tools.call("loom_read_screen", ["id": "s"])["source"] as? String, mine(v1))

        let v2 = v1.replacingOccurrences(of: "Text(\"title\")", with: "Text(\"Title\")")
        try v2.write(to: base, atomically: true, encoding: .utf8)
        setVersioning(build: "101")
        XCTAssertEqual(tools.call("loom_read_screen", ["id": "s"])["source"] as? String, v2, "a stale change is not what the agent reads")
        guard case .pending = host.reconciler.reconcile(id: "s") else { return XCTFail() }
        XCTAssertEqual(host.screens().first?.origin, "bundled, change waiting to be redone")
        let pending = try XCTUnwrap(tools.call("loom_pending_changes", [:])["changes"] as? [[String: Any]])
        XCTAssertEqual(pending.first?["id"] as? String, "s")
        XCTAssertEqual(pending.first?["request"] as? String, "rename the title")
        XCTAssertTrue((pending.first?["diff"] as? String)?.contains("+    Text(\"my title\")") == true)
        let failed = try XCTUnwrap(tools.call("loom_pending_changes", ["failed": "s", "reason": "no title"])["changes"] as? [[String: Any]])
        XCTAssertEqual(failed.first?["state"] as? String, "failed")
    }
}
