import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI

final class ScreenResolverTests: XCTestCase {
    private final class Prelude: LoomPreludeLookup {
        var answer: (Document, LoomScreenOrigin)?
        var asked: [String] = []
        var refused: [String] = []

        func refuse(_ id: String) { refused.append(id) }

        func lookup(id: String, bundled: Document, resolver: LoomScreenResolver) -> (Document, LoomScreenOrigin)? {
            asked.append(id)
            return answer
        }
    }

    private struct Broken: Error {}

    private let key = Data((0..<32).map { UInt8($0) })
    private let base = "state query = \"\"\nText(\"served\")"
    private let changed = "state query = \"\"\nText(\"changed\")"
    private let prelude = Prelude()
    private var root: URL!
    private var overrides: URL!
    private var savedCompile = LoomCompilation.compile
    private var savedCompileWithModules = LoomCompilation.compileWithModules

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-resolver-\(UUID().uuidString)").resolvingSymlinksInPath()
        overrides = root.appendingPathComponent("overrides")
        try? FileManager.default.createDirectory(at: overrides, withIntermediateDirectories: true)
        savedCompile = LoomCompilation.compile
        savedCompileWithModules = LoomCompilation.compileWithModules
        LoomCompilation.compile = { try LoomCompiler.compileWithSourceMap($0, prelude: $1, libraries: $2, trust: $3) }
        LoomCompilation.compileWithModules = { try LoomCompiler.compileWithSourceMap($0, prelude: $1, libraries: $2, trust: $3, modules: $4, sourceID: $5) }
    }

    override func tearDown() {
        LoomCompilation.compile = savedCompile
        LoomCompilation.compileWithModules = savedCompileWithModules
        LoomScreenResolver.activeSkin = nil
        LoomScreenResolver.lockedScreen = nil
        LoomScreenResolver.versioning = nil
        LoomScreenResolver.sources = nil
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func resolver() -> LoomScreenResolver {
        var resolver = LoomScreenResolver(directory: overrides, prelude: nil, signer: LoomOverrideSigner { [key] in key }, requireSignatures: true)
        resolver.preludeLookup = prelude
        return resolver
    }

    private func compile(_ source: String) throws -> Document {
        try LoomCompiler.compile(source, trust: .user)
    }

    private func origin(_ resolver: LoomScreenResolver) throws -> LoomScreenOrigin {
        let bundled = try compile(base)
        let (document, origin) = resolver.resolve(id: "news", bundled: bundled)
        if !origin.isUserChange { XCTAssertEqual(document, bundled) }
        return origin
    }

    private var change: URL { overrides.appendingPathComponent("news.loom") }

    func testAChangeWinsOverThePreludeAndThePreludeOverTheServedScreen() throws {
        let resolver = resolver()
        XCTAssertEqual(try origin(resolver), .bundled)
        prelude.answer = (try compile("state query = \"\"\nText(\"styled\")"), .userPrelude(root))
        XCTAssertEqual(try origin(resolver), .userPrelude(root))
        XCTAssertEqual(prelude.asked, ["news", "news"])
        try resolver.writeOverride(id: "news", source: changed)
        let (document, origin) = resolver.resolve(id: "news", bundled: try compile(base))
        XCTAssertEqual(origin, .override(change))
        XCTAssertEqual(document, try compile(changed))
        XCTAssertEqual(prelude.asked.count, 2)
        try resolver.removeOverride(id: "news")
        XCTAssertEqual(try self.origin(resolver), .userPrelude(root))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: overrides.path), [])
    }

    func testOnlyASignedCopyIsShown() throws {
        var resolver = resolver()
        try resolver.writeOverride(id: "news", source: changed)
        try Data(base.utf8).write(to: change)
        XCTAssertEqual(try origin(resolver), .rejectedOverride(change, "signature does not match"))
        resolver.signer = nil
        XCTAssertEqual(try origin(resolver), .rejectedOverride(change, "no signing key"))
        XCTAssertThrowsError(try resolver.writeOverride(id: "news", source: changed))
        try FileManager.default.removeItem(at: LoomScreenResolver.signatureURL(change))
        XCTAssertEqual(try origin(resolver), .rejectedOverride(change, "not signed"))
        resolver.requireSignatures = false
        XCTAssertEqual(try origin(resolver), .override(change))
    }

    func testABrokenChangeKeepsTheServedScreenAndSaysWhy() throws {
        let resolver = resolver()
        try resolver.writeOverride(id: "news", source: "Text(\"changed\")")
        XCTAssertEqual(try origin(resolver), .rejectedOverride(change, "missing state: query"))
        try resolver.writeOverride(id: "news", source: "Text(")
        guard case let .rejectedOverride(url, reason) = try origin(resolver) else { return XCTFail("a change that does not compile is shown") }
        XCTAssertEqual(url, change)
        XCTAssertFalse(reason.isEmpty)
        try resolver.writeOverride(id: "news", source: String(repeating: " ", count: LoomRuntimeLimits.sourceBytes + 1))
        XCTAssertEqual(try origin(resolver), .rejectedOverride(change, "expected a regular Loom source file of at most 1 MiB"))
        try resolver.removeOverride(id: "news")
        let binary = overrides.appendingPathComponent("news.loomb")
        try Data([1]).write(to: binary)
        XCTAssertEqual(try origin(resolver), .rejectedOverride(binary, "only .loom source files are accepted"))
        XCTAssertThrowsError(try resolver.writeOverride(id: "../news", source: changed))
    }

    func testAChangeOfAnotherVersionOfTheScreenIsOutdated() throws {
        var screen = "1"
        LoomScreenResolver.versioning = LoomOverrideVersioning(flavour: "beta", build: "100", abi: "abi", screen: { _ in screen })
        let resolver = resolver()
        try resolver.writeOverride(id: "news", source: changed, request: "bigger", baseSource: base)
        XCTAssertEqual(try origin(resolver), .override(change))
        var record = try XCTUnwrap(resolver.record(id: "news"))
        XCTAssertEqual(record.request, "bigger")
        XCTAssertEqual(record.baseSource, LoomOverrideRecord.sha256(base))
        screen = "2"
        let outdated = try origin(resolver)
        XCTAssertTrue(LoomScreenResolver.isOutdated(outdated))
        XCTAssertNil(resolver.activeOverrideSource(id: "news"))
        screen = "1"
        record.state = .pending
        try resolver.writeRecord(record)
        XCTAssertEqual(try origin(resolver), .rejectedOverride(change, "outdated: the change is waiting to be redone (pending)"))
        try FileManager.default.removeItem(at: resolver.recordURL(id: "news"))
        XCTAssertEqual(try origin(resolver), .rejectedOverride(change, "outdated: the change has no version record, so its base is unknown"))
        XCTAssertFalse(LoomScreenResolver.isOutdated(.rejectedOverride(change, "not signed")))
    }

    func testLockedAndSensitiveScreensStayServed() throws {
        var resolver = resolver()
        try resolver.writeOverride(id: "news", source: changed)
        LoomScreenResolver.lockedScreen = { $0 == "news" }
        XCTAssertEqual(try origin(resolver), .bundled)
        XCTAssertThrowsError(try resolver.writeOverride(id: "news", source: base))
        LoomScreenResolver.lockedScreen = nil
        let sensitive = try compile("meta sensitive = true\n" + base)
        XCTAssertEqual(resolver.resolve(id: "news", bundled: sensitive).1, .bundled)
        XCTAssertEqual(prelude.refused, ["news"])
        XCTAssertEqual(resolver.validate(id: "news", source: changed, bundled: sensitive), "news is a sensitive screen and can't be changed")
        resolver.overrideTrust = .app
        XCTAssertEqual(resolver.resolve(id: "news", bundled: sensitive).1, .override(change))
        XCTAssertEqual(prelude.refused.count, 1)
    }

    func testASkinReplacesOnlyAScreenWithTheSameContract() throws {
        var replacement: Document? = try compile("state query = \"\"\nVStack { Text(\"styled\") }")
        var failed = false, locked = false
        let source = root.appendingPathComponent("ocean.skin")
        LoomScreenResolver.activeSkin = {
            LoomScreenResolver.Skin(prelude: nil, source: source, isLocked: { _ in locked }, replacement: { _ in replacement }, failed: { _ in failed })
        }
        let resolver = resolver()
        let bundled = try compile("meta width = 320\n" + base)
        let (document, shown) = resolver.resolve(id: "news", bundled: bundled)
        XCTAssertEqual(shown, .skin)
        XCTAssertEqual(document.meta, bundled.meta)
        XCTAssertEqual(document.nodes, replacement?.nodes)
        failed = true
        XCTAssertEqual(try origin(resolver), .bundled)
        failed = false
        locked = true
        XCTAssertEqual(try origin(resolver), .bundled)
        locked = false
        replacement = try compile("Text(\"styled\")")
        XCTAssertEqual(try origin(resolver), .bundled)
        XCTAssertEqual(prelude.asked, [])
        replacement = nil
        XCTAssertEqual(try origin(resolver), .bundled)
        XCTAssertEqual(prelude.asked, ["news"])
    }

    func testAProtectedScreenTakesOnlyTheProtectedComponentsOfASkin() throws {
        let replacement = try compile(changed)
        let source = root.appendingPathComponent("ocean.skin")
        let skin = LoomScreenResolver.Skin(prelude: "a", protectedPrelude: "b", source: source, isLocked: { _ in false }, isProtected: { $0 == "news" },
                                           replacement: { _ in replacement }, failed: { _ in false }, official: true)
        LoomScreenResolver.activeSkin = { skin }
        XCTAssertEqual(skin.prelude(for: "news", base: "a"), "b")
        XCTAssertEqual(skin.prelude(for: "chat", base: "a"), "a")
        XCTAssertEqual(try origin(resolver()), .bundled)
        XCTAssertEqual(prelude.asked, ["news"])
        XCTAssertTrue(LoomScreenOrigin.userPrelude(source).isOfficialSkin)
        XCTAssertFalse(LoomScreenOrigin.userPrelude(root).isOfficialSkin)
    }

    func testAcceptedComponentsFollowThePrelude() throws {
        var resolver = resolver()
        resolver.prelude = "let pad = 8"
        XCTAssertEqual(resolver.effectivePrelude, "let pad = 8")
        try resolver.writeComponents("let pad = 20")
        XCTAssertEqual(resolver.effectivePrelude, "let pad = 8\nlet pad = 20")
        XCTAssertEqual(resolver.userComponents()?.source, "let pad = 20")
        try Data("let pad = 30".utf8).write(to: XCTUnwrap(resolver.componentsURL))
        XCTAssertNil(resolver.userComponents())
        XCTAssertEqual(resolver.effectivePrelude, "let pad = 8")
        try resolver.removeComponents()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: overrides.path), [])
        resolver.directory = nil
        XCTAssertThrowsError(try resolver.writeComponents("let pad = 20"))
    }

    private func serve() throws -> (resolver: LoomScreenResolver, bundled: Document) {
        let served = root.appendingPathComponent("served")
        try FileManager.default.createDirectory(at: served, withIntermediateDirectories: true)
        let screen = served.appendingPathComponent("news.loom")
        try Data("import \"./row.loom\"\nstate query = \"\"\nVStack { Row() }".utf8).write(to: screen)
        try Data("component Row() { Text(\"served\") }".utf8).write(to: served.appendingPathComponent("row.loom"))
        let catalog = LoomSourceCatalog()
        catalog.update(screens: ["news": screen])
        LoomScreenResolver.sources = catalog
        let source = try XCTUnwrap(catalog.source(of: "news"))
        let bundled = try LoomCompiler.compile(source.text, trust: .user, modules: LoomModules.fileResolver(root: served), sourceID: source.url.path)
        return (resolver(), bundled)
    }

    private func changeRow(_ source: String?, at time: TimeInterval, _ resolver: LoomScreenResolver) throws {
        if let source { try resolver.writeOverride(id: "row", source: source) } else { try resolver.removeOverride(id: "row") }
        #if !os(Windows)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: overrides.path)
        #endif
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
    }

    func testAChangedModuleReachesTheScreensThatImportIt() throws {
        let (resolver, bundled) = try serve()
        let module = overrides.appendingPathComponent("row.loom")
        XCTAssertEqual(resolver.resolve(id: "news", bundled: bundled).1, .bundled)
        try changeRow("component Row() { Text(\"changed\") }", at: 1000, resolver)
        let (document, origin) = resolver.resolve(id: "news", bundled: bundled)
        XCTAssertEqual(origin, .override(module))
        XCTAssertNotEqual(document, bundled)
        try changeRow("component Row(", at: 2000, resolver)
        let (kept, rejected) = resolver.resolve(id: "news", bundled: bundled)
        XCTAssertEqual(kept, bundled)
        guard case .rejectedOverride(module, _) = rejected else { return XCTFail("\(rejected)") }
        try changeRow(nil, at: 3000, resolver)
        XCTAssertEqual(resolver.resolve(id: "news", bundled: bundled).1, .bundled)
        XCTAssertEqual(LoomScreenResolver.moduleDependents(["row"], among: ["news", "chat"]), ["news"])
    }

    func testAModuleIsCheckedWithTheScreensThatImportIt() throws {
        let (resolver, _) = try serve()
        XCTAssertNil(resolver.validateModule(id: "row", source: "component Row() { Text(\"changed\") }"))
        XCTAssertTrue(resolver.validateModule(id: "row", source: "component Line() { Text(\"changed\") }")?.hasPrefix("news does not compile with it") == true)
        XCTAssertEqual(resolver.validateModule(id: "other", source: base), "no screen imports other")
        LoomScreenResolver.lockedScreen = { $0 == "news" }
        LoomScreenResolver.sources?.update(screens: [:])
        XCTAssertFalse(resolver.isModule("row"))
    }

    func testTheCompileCacheKeepsTheLastResultOfAScreen() throws {
        let cache = LoomOverrideCompileCache()
        let document = try compile(base)
        func get(_ source: String = "a", prelude: String? = nil, trust: LoomTrust = .user, refuses: Bool = false, _ result: @escaping () throws -> Document) -> Document? {
            try? cache.document(id: "news", source: Data(source.utf8), prelude: prelude, trust: trust, refusesSensitive: refuses, compile: result)
        }
        XCTAssertEqual(get { document }, document)
        XCTAssertEqual(get { throw Broken() }, document)
        XCTAssertEqual(cache.compiles, 1)
        XCTAssertNil(get("b") { throw Broken() })
        XCTAssertNil(get("b") { document })
        XCTAssertEqual(cache.compiles, 2)
        XCTAssertNil(get("c") { throw LoomCompilation.Failure(message: "restarting", transient: true) })
        XCTAssertEqual(get("c") { document }, document)
        XCTAssertEqual(cache.compiles, 4)
        for (prelude, trust, refuses) in [("p", LoomTrust.user, false), ("p", .app, false), ("p", .app, true)] {
            XCTAssertEqual(get("c", prelude: prelude, trust: trust, refuses: refuses) { document }, document)
        }
        XCTAssertEqual(cache.compiles, 7)
    }
}
