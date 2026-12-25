import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools

final class OverrideReconcilerTests: XCTestCase {
    let key = Data((0..<32).map { UInt8($0 &* 5 &+ 1) })
    var build = "100"
    var abi = String(repeating: "a", count: 64)
    var revision: Int64 = 0
    var served: [String: String] = [:]
    var bases: [String: String] = [:]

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
        LoomCompilation.useCompiler { _ in nil }
        build = "100"
        abi = String(repeating: "a", count: 64)
        revision = 0
        served = [:]
        bases = ["s": v1]
        LoomScreenResolver.versioning = LoomOverrideVersioning(flavour: "beta", build: "100", abi: abi, revision: { [unowned self] in self.revision }, screen: { [unowned self] in self.served[$0] ?? "" })
        refreshVersioning()
    }

    override func tearDown() {
        LoomScreenResolver.versioning = nil
        LoomScreenResolver.lockedScreen = nil
        super.tearDown()
    }

    func refreshVersioning() {
        LoomScreenResolver.versioning = LoomOverrideVersioning(flavour: "beta", build: build, abi: abi, revision: { [unowned self] in self.revision }, screen: { [unowned self] in self.served[$0] ?? "" })
    }

    func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-versions-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func resolver(_ dir: URL) -> LoomScreenResolver {
        let signer = LoomOverrideSigner { [key] in key }
        return LoomScreenResolver(directory: dir, prelude: nil, signer: signer, requireSignatures: true)
    }

    func reconciler(_ resolver: LoomScreenResolver) -> LoomOverrideReconciler {
        LoomOverrideReconciler(resolver: resolver, baseSource: { [unowned self] in self.bases[$0] }, bundledDocument: { [unowned self] id in
            self.bases[id].flatMap { try? LoomCompiler.compile($0) }
        })
    }

    func bundled(_ id: String = "s") throws -> Document { try LoomCompiler.compile(bases[id] ?? v1) }

    func shown(_ resolver: LoomScreenResolver, _ id: String = "s") throws -> Bool {
        if case .override = resolver.resolve(id: id, bundled: try bundled(id)).1 { return true }
        return false
    }

    func mine(_ base: String) -> String { base.replacingOccurrences(of: "Text(\"title\")", with: "Text(\"my title\")") }

    func testNeverShowsAChangeWhoseBaseChanged() throws {
        let dir = tempDir()
        let resolver = resolver(dir)
        try resolver.writeOverride(id: "s", source: mine(v1), baseSource: v1)
        XCTAssertTrue(try shown(resolver))
        build = "101"
        refreshVersioning()
        let origin = resolver.resolve(id: "s", bundled: try bundled()).1
        guard case let .rejectedOverride(_, why) = origin else { return XCTFail("a stale copy was shown") }
        XCTAssertTrue(why.contains("beta 100"), why)
        XCTAssertTrue(LoomScreenResolver.isOutdated(origin), "hosts switch to the new screen for an outdated copy")
        XCTAssertFalse(LoomScreenResolver.isOutdated(.rejectedOverride(URL(fileURLWithPath: "/x"), "signature does not match")))
        build = "100"
        refreshVersioning()
        served["s"] = String(repeating: "c", count: 64)
        revision = 7
        XCTAssertFalse(try shown(resolver), "a channel revision that changed the screen hides the stale copy")
        served["s"] = nil
        XCTAssertTrue(try shown(resolver), "a revision that didn't touch the screen keeps it")
        abi = String(repeating: "b", count: 64)
        refreshVersioning()
        XCTAssertFalse(try shown(resolver), "an ABI change hides the copy until it is checked again")
    }

    func testUnknownBaseIsHiddenAndQueued() throws {
        let dir = tempDir()
        let resolver = resolver(dir)
        let versioning = LoomScreenResolver.versioning
        LoomScreenResolver.versioning = nil
        try resolver.writeOverride(id: "s", source: mine(v1))
        LoomScreenResolver.versioning = versioning
        XCTAssertNil(resolver.record(id: "s"))
        guard case let .rejectedOverride(_, why) = resolver.resolve(id: "s", bundled: try bundled()).1 else { return XCTFail("an override without a record was shown") }
        XCTAssertTrue(why.contains("unknown"), why)
        let reconciler = reconciler(resolver)
        guard case .pending = reconciler.reconcile(id: "s") else { return XCTFail("an unknown base must queue a redo") }
        let record = try XCTUnwrap(resolver.record(id: "s"))
        XCTAssertEqual(record.state, .pending)
        XCTAssertNil(record.base)
        XCTAssertEqual(reconciler.pending().map { $0.id }, ["s"])
        XCTAssertFalse(try shown(resolver))
    }

    func testCleanMergeIsReapplied() throws {
        let dir = tempDir()
        let resolver = resolver(dir)
        try resolver.writeOverride(id: "s", source: mine(v1), request: "rename the title", baseSource: v1)
        let reconciler = reconciler(resolver)
        XCTAssertEqual(reconciler.reconcile(id: "s"), .current)
        XCTAssertTrue(reconciler.staleIDs().isEmpty)
        let v2 = v1.replacingOccurrences(of: "Text(\"five\")", with: "Text(\"five, fixed\")")
        bases["s"] = v2
        build = "101"
        refreshVersioning()
        XCTAssertFalse(try shown(resolver))
        XCTAssertEqual(reconciler.staleIDs(), ["s"])
        XCTAssertEqual(reconciler.reconcile(), ["s": .reapplied])
        XCTAssertTrue(reconciler.staleIDs().isEmpty)
        let merged = try XCTUnwrap(reconciler.previousSource(id: "s"))
        XCTAssertEqual(merged, mine(v2))
        let record = try XCTUnwrap(resolver.record(id: "s"))
        XCTAssertEqual(record.state, .reapplied)
        XCTAssertEqual(record.base?.build, "101")
        XCTAssertEqual(record.request, "rename the title")
        XCTAssertEqual(record.baseSource, LoomOverrideRecord.sha256(v2))
        XCTAssertTrue(try shown(resolver))
        XCTAssertEqual(reconciler.reconcile(id: "s"), .current)
    }

    func testUnchangedSourceFollowsABuildOrABIChange() throws {
        let dir = tempDir()
        let resolver = resolver(dir)
        try resolver.writeOverride(id: "s", source: mine(v1), baseSource: v1)
        abi = String(repeating: "d", count: 64)
        build = "102"
        refreshVersioning()
        let reconciler = reconciler(resolver)
        XCTAssertEqual(reconciler.reconcile(id: "s"), .reapplied)
        XCTAssertEqual(resolver.record(id: "s")?.base?.abi, abi)
        XCTAssertTrue(try shown(resolver))
    }

    func testABIChangeThatBreaksTheChangeQueuesARedo() throws {
        let dir = tempDir()
        let resolver = resolver(dir)
        let ours = v1.replacingOccurrences(of: "Text(\"title\")", with: "Text(\"title \\(on)\")")
        try resolver.writeOverride(id: "s", source: ours, baseSource: v1)
        let v2 = v1.replacingOccurrences(of: "state on = false", with: "state on = false\nstate count = 0")
        bases["s"] = v2
        abi = String(repeating: "e", count: 64)
        refreshVersioning()
        let reconciler = reconciler(resolver)
        XCTAssertEqual(reconciler.reconcile(id: "s"), .reapplied, "a new state slot merges cleanly")
        XCTAssertTrue(reconciler.previousSource(id: "s")?.contains("state count = 0") == true)

        bases["s"] = v2.replacingOccurrences(of: "state on = false", with: "state enabled = false").replacingOccurrences(of: "Toggle(value: on)", with: "Toggle(value: enabled)")
        abi = String(repeating: "f", count: 64)
        refreshVersioning()
        guard case let .pending(reason) = reconciler.reconcile(id: "s") else { return XCTFail("a merge that no longer compiles must not be shown") }
        XCTAssertTrue(reason.contains("fails the checks"), reason)
        XCTAssertFalse(try shown(resolver))
    }

    func testConflictQueuesARedoAndTheRedoCompletesIt() throws {
        let dir = tempDir()
        let resolver = resolver(dir)
        try resolver.writeOverride(id: "s", source: mine(v1), request: "rename the title", baseSource: v1)
        let v2 = v1.replacingOccurrences(of: "Text(\"title\")", with: "Text(\"Title\")")
        bases["s"] = v2
        build = "101"
        refreshVersioning()
        let reconciler = reconciler(resolver)
        guard case let .pending(reason) = reconciler.reconcile(id: "s") else { return XCTFail("a conflict must queue a redo") }
        XCTAssertTrue(reason.contains("conflicts"), reason)
        XCTAssertFalse(try shown(resolver))
        XCTAssertEqual(reconciler.reconcile(id: "s"), .pending(reason))
        let queued = reconciler.pending()
        XCTAssertEqual(queued.map { $0.id }, ["s"])
        XCTAssertEqual(queued.first?.request, "rename the title")
        XCTAssertEqual(queued.first?.base?.build, "100")

        reconciler.markRedoRequested(id: "s")
        XCTAssertEqual(resolver.record(id: "s")?.attempts, 1)
        XCTAssertNotNil(resolver.record(id: "s")?.redoRequested)

        try reconciler.markFailed(id: "s", reason: "could not find the title")
        XCTAssertEqual(resolver.record(id: "s")?.state, .failed)
        XCTAssertEqual(reconciler.reconcile(id: "s"), .failed("could not find the title"))
        XCTAssertTrue(reconciler.pending().isEmpty)
        try reconciler.retry(id: "s")
        XCTAssertEqual(reconciler.pending().map { $0.id }, ["s"])

        let redone = v2.replacingOccurrences(of: "Text(\"Title\")", with: "Text(\"my title\")")
        try resolver.writeOverride(id: "s", source: redone, request: "rename the title", baseSource: v2)
        let record = try XCTUnwrap(resolver.record(id: "s"))
        XCTAssertEqual(record.state, .current)
        XCTAssertEqual(record.attempts, 0)
        XCTAssertEqual(record.request, "rename the title")
        XCTAssertEqual(record.base?.build, "101")
        XCTAssertTrue(try shown(resolver))
        XCTAssertTrue(reconciler.pending().isEmpty)
    }

    func testMissingNewSourceKeepsTheNewScreen() throws {
        let dir = tempDir()
        let resolver = resolver(dir)
        try resolver.writeOverride(id: "s", source: mine(v1), baseSource: v1)
        served["s"] = String(repeating: "9", count: 64)
        revision = 12
        bases["s"] = nil
        let reconciler = reconciler(resolver)
        guard case let .pending(reason) = reconciler.reconcile(id: "s") else { return XCTFail() }
        XCTAssertTrue(reason.contains("not available"), reason)
        XCTAssertFalse(try shown(resolver))
        served["s"] = nil
        bases["s"] = v1
        XCTAssertEqual(reconciler.reconcile(id: "s"), .reapplied, "when the old screen returns, the change comes back")
        XCTAssertTrue(try shown(resolver))
    }

    func testLockedScreensStayLocked() throws {
        let dir = tempDir()
        let resolver = resolver(dir)
        bases["auth.phone"] = v1
        try resolver.writeOverride(id: "auth.phone", source: mine(v1), baseSource: v1)
        LoomScreenResolver.lockedScreen = { $0.hasPrefix("auth.") }
        build = "101"
        refreshVersioning()
        let reconciler = reconciler(resolver)
        XCTAssertEqual(reconciler.reconcile(id: "auth.phone"), .skipped("locked screen"))
        XCTAssertEqual(resolver.resolve(id: "auth.phone", bundled: try bundled("auth.phone")).1, .bundled)
    }

    func testLegacyPendingRecordRecoversWhenNewBuildHasTheSameBaseSource() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let resolver = resolver(dir)
        try resolver.writeOverride(id: "s", source: mine(v1), baseSource: v1)
        var record = try XCTUnwrap(resolver.record(id: "s"))
        record.diff = ""
        record.state = .pending
        try resolver.writeRecord(record)
        build = "101"
        refreshVersioning()
        XCTAssertEqual(reconciler(resolver).reconcile(id: "s"), .reapplied)
        XCTAssertEqual(resolver.activeOverrideSource(id: "s"), mine(v1))
        XCTAssertFalse(try XCTUnwrap(resolver.record(id: "s")).diff.isEmpty)
    }
}
