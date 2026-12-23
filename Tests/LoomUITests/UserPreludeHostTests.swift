import QuartzCore
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTools
@testable import LoomUI

final class UserPreludeHostTests: XCTestCase {
    let key = Data((0..<32).map { UInt8(truncatingIfNeeded: $0 &* 11 &+ 5) })
    let prelude = """
    let pageInset = 20
    let rowInset = 14
    component Inset() { VStack(spacing: 0) { content }.padding(h: pageInset) }
    """
    let sources = [
        "settings.main": "state on = false\nText(pageInset)",
        "settings.rows": "state query = \"\"\nInset { Text(rowInset) }",
        "settings.locked": "Text(pageInset)",
        "pay.sheet": "meta sensitive = true\nText(pageInset)",
        "player": "import host\nstate on = false\nText(pageInset).onTap { host.logout() }",
    ]
    var directory: URL!
    var cacheDirectory: URL!
    var componentsFile: URL { directory.appendingPathComponent("components.loom") }

    override func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-user-prelude-host-\(UUID().uuidString)")
        directory = root.appendingPathComponent("overrides")
        cacheDirectory = root.appendingPathComponent("cache")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        LoomScreenResolver.lockedScreen = { $0 == "settings.locked" }
    }

    override func tearDown() {
        LoomOverrideWatcher.shared(directory).stop()
        LoomScreenResolver.lockedScreen = nil
        try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
        super.tearDown()
    }

    func resolver(_ store: LoomUserPrelude? = nil) -> LoomScreenResolver {
        var resolver = LoomScreenResolver(directory: directory, prelude: prelude, signer: LoomOverrideSigner { [key] in key }, requireSignatures: true)
        resolver.libraries = OverrideAccessTests.libraries()
        resolver.grantsAppAccess = true
        resolver.userPrelude = store
        return resolver
    }

    func bundled(_ id: String) throws -> Document {
        try LoomCompiler.compile(try XCTUnwrap(sources[id]), prelude: prelude, libraries: OverrideAccessTests.libraries(), trust: .app)
    }

    func install(_ store: LoomUserPrelude) -> LoomScreenResolver {
        let resolver = resolver(store)
        let folder: URL? = cacheDirectory
        let screens = sources.keys.sorted().map { [sources] id in LoomUserPrelude.Screen(id: id, source: { sources[id].map { Data($0.utf8) } }) }
        store.install(resolver: resolver, abi: "abi-1", cacheDirectory: folder, servedKey: { _ in "" }, screens: { $0(screens) })
        XCTAssertTrue(store.waitUntilIdle())
        return resolver
    }

    func text(_ document: Document) -> String? {
        var found: String?
        LoomRuntime(document: document).root.forEachDescendant { if found == nil, $0.kind == .text { found = $0.style.text } }
        return found ?? LoomRuntime(document: document).root.style.text
    }

    func writeComponents(_ source: String) throws {
        try resolver().writeComponents(source)
    }

    func skin(inset: Int, file: String) -> LoomScreenResolver.Skin {
        LoomScreenResolver.Skin(prelude: prelude.replacingOccurrences(of: "pageInset = 20", with: "pageInset = \(inset)"),
                                source: directory.appendingPathComponent("Skins/\(file).tgskin"),
                                isLocked: { _ in false }, replacement: { _ in nil }, failed: { _ in false })
    }

    func testSwitchInsideAnAppearanceChangeStagesLateSubscribersBeyondTheRetentionBudget() throws {
        var active: LoomScreenResolver.Skin?
        LoomScreenResolver.activeSkin = { active }
        defer { LoomScreenResolver.activeSkin = nil }
        let store = LoomUserPrelude()
        store.retainedCount = 0
        var open: Set<String> = ["settings.main"]
        store.subscribedIDs = { open }
        let resolver = install(store)
        let main = try bundled("settings.main"), rows = try bundled("settings.rows")
        let next = skin(inset: 31, file: "alternate")
        let ready = expectation(description: "swap")
        let ticket = Progress(totalUnitCount: 1)
        store.prepareSwitch(next, cancelled: { ticket.isCancelled }) { _ in XCTFail("cancelled switch") }
        ticket.cancel()
        store.prepareSwitch(next, cancelled: { false }) { success in
            XCTAssertTrue(success)
            let before = store.counters.decodes
            XCTAssertNil(active)
            var revealed = false
            LoomView.replaceAppearance {
                XCTAssertTrue(CATransaction.disableActions())
                active = next
                store.componentsChanged()
                LoomView.afterAppearanceChange { revealed = true }
                XCTAssertEqual(resolver.resolve(id: "settings.main", bundled: main).1, .userPrelude(next.source))
                XCTAssertEqual(resolver.resolve(id: "settings.rows", bundled: rows).1, .userPrelude(next.source))
                XCTAssertFalse(revealed)
            }
            XCTAssertTrue(revealed)
            XCTAssertFalse(LoomView.isReplacingAppearance)
            XCTAssertEqual(store.counters.decodes, before)
            ready.fulfill()
        }
        open.insert("settings.rows")
        wait(for: [ready], timeout: 30)
        XCTAssertTrue(store.waitUntilIdle())
    }

    func testOpenScreensFollowTheComponentsFileThroughTheWatcher() throws {
        let watcher = LoomOverrideWatcher.shared(directory)
        watcher.coalescing = 10
        let resolver = install(watcher.userPrelude)
        watcher.start { resolver.warm(id: $0) }
        _ = watcher.scans
        let bundled = try bundled("settings.main")
        let lock = NSLock()
        var origins: [LoomScreenOrigin] = []
        let subscription = watcher.subscribe(id: "settings.main") {
            let origin = resolver.resolve(id: "settings.main", bundled: bundled).1
            lock.lock()
            origins.append(origin)
            lock.unlock()
        }
        let components = directory.appendingPathComponent("components.loom")
        func settle() -> [LoomScreenOrigin] {
            watcher.flush()
            XCTAssertTrue(watcher.userPrelude.waitUntilIdle())
            watcher.flush()
            lock.lock()
            defer { lock.unlock() }
            return origins
        }
        try writeComponents("let pageInset = 40")
        let afterWrite = settle()
        XCTAssertEqual(afterWrite.first, .userPreludeFallback(components, LoomUserPrelude.waitingReason), "the screen shows its served document until it is warm")
        XCTAssertEqual(afterWrite.last, .userPrelude(components), "then it reloads with the recompiled document")
        XCTAssertEqual(text(resolver.resolve(id: "settings.main", bundled: bundled).0), "40")
        XCTAssertEqual(watcher.userPrelude.retainedScreens, 5, "three compiled screens and two ineligible ones")

        try FileManager.default.removeItem(at: components)
        try? FileManager.default.removeItem(at: LoomScreenResolver.signatureURL(components))
        let afterRemove = settle()
        XCTAssertEqual(afterRemove.last, .bundled, "removing the file brings the served screen back")
        XCTAssertFalse(watcher.userPrelude.isActive)
        XCTAssertEqual(watcher.userPrelude.retainedScreens, 0, "removing the file drops the whole index")
        XCTAssertEqual(resolver.resolve(id: "settings.main", bundled: bundled).0, bundled)
        withExtendedLifetime(subscription) {}
    }

    func testAgentToolsWriteDryRunAndRevertTheComponents() throws {
        let renders = directory.deletingLastPathComponent().appendingPathComponent("renders")
        let host = LoomDirectoryHost(bundled: { [:] }, overrides: directory, renderDirectory: renders, prelude: prelude, context: { LoomUIContext(theme: .light, localize: { $0 }) }, signer: LoomOverrideSigner { [key] in key }, requireSignatures: true, grantsAppAccess: true)
        let tools = LoomAgentTools(host: host)
        let read = tools.call("loom_read_components", [:])
        XCTAssertEqual(read["constants"] as? [[String: String]], [["name": "pageInset", "value": "20"], ["name": "rowInset", "value": "14"]])
        let dry = tools.call("loom_write_components", ["source": "let pageInset = 24", "dry_run": true])
        XCTAssertEqual(dry["written"] as? Bool, false)
        XCTAssertEqual(dry["constants"] as? [String], ["pageInset"])
        XCTAssertTrue((dry["diff"] as? String)?.contains("+let pageInset = 24") == true, "\(dry)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("components.loom").path))
        XCTAssertEqual(tools.call("loom_write_components", ["source": "let pageInset = 24"])["ok"] as? Bool, true)
        XCTAssertEqual(host.resolver.signature(of: directory.appendingPathComponent("components.loom")), .signed)
        XCTAssertEqual(tools.call("loom_read_components", [:])["constants"] as? [[String: String]], [["name": "pageInset", "value": "20", "user": "24"], ["name": "rowInset", "value": "14"]])
        XCTAssertEqual(tools.call("loom_write_components", ["source": "let pageInset = "])["ok"] as? Bool, false)
        let reverted = tools.call("loom_revert_components", [:])
        XCTAssertEqual(reverted["version"] as? Int, 0, "\(reverted)")
        XCTAssertEqual(reverted["canRedo"] as? Bool, true, "\(reverted)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("components.loom").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("components.loom.sig").path))
        XCTAssertEqual(tools.call("loom_redo", ["id": "components"])["version"] as? Int, 1)
        XCTAssertEqual(host.components(), "let pageInset = 24")
    }

    func testMemoryPressureDropsRetainedDocuments() throws {
        try writeComponents("let pageInset = 40")
        let store = LoomUserPrelude()
        let resolver = install(store)
        XCTAssertEqual(text(resolver.resolve(id: "settings.main", bundled: try bundled("settings.main")).0), "40")
        XCTAssertEqual(store.retainedDocuments.count, 1)
        LoomCaches.purge()
        XCTAssertEqual(store.retainedDocuments.count, 0)
        XCTAssertTrue(LoomUserPrelude.caches == LoomCaches.self)
    }
}
