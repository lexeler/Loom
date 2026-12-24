import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools

extension UserPreludeTests {
    var skinFile: URL { directory.appendingPathComponent("Skins/test.tgskin") }

    func activateSkin(inset: Int) {
        let text = prelude.replacingOccurrences(of: "pageInset = 20", with: "pageInset = \(inset)")
        let source = skinFile
        LoomScreenResolver.activeSkin = {
            LoomScreenResolver.Skin(prelude: text, source: source, isLocked: { _ in false }, replacement: { _ in nil }, failed: { _ in false })
        }
    }

    func relaunch(abi: String = "abi-1", signer: LoomOverrideSigner? = nil) -> (LoomUserPrelude, LoomScreenResolver, () -> Int) {
        let store = LoomUserPrelude()
        var resolver = self.resolver(store)
        if let signer { resolver.signer = signer }
        var asked = 0
        let folder: URL? = cacheDirectory
        store.install(resolver: resolver, abi: abi, cacheDirectory: folder, servedKey: { [weak self] in self?.served[$0] ?? "" },
                      screens: { [weak self] completion in
                          asked += 1
                          completion(self?.screens())
                      }, warm: false)
        return (store, resolver, { asked })
    }

    func testARelaunchShowsSkinnedScreensBeforeTheWarmUp() throws {
        activateSkin(inset: 23)
        defer { LoomScreenResolver.activeSkin = nil }
        _ = install(LoomUserPrelude())
        let before = counter.counts.main + counter.counts.background

        let (store, resolver, asked) = relaunch()
        XCTAssertTrue(store.isPrimed)
        let main = try bundled("settings.main")
        let (document, origin) = resolver.resolve(id: "settings.main", bundled: main)
        XCTAssertEqual(origin, .userPrelude(skinFile), "the first resolve after a relaunch already takes the skinned copy")
        XCTAssertEqual(text(document), "23")
        XCTAssertEqual(text(resolver.resolve(id: "settings.rows", bundled: try bundled("settings.rows")).0), "14")
        XCTAssertEqual(resolver.resolve(id: "settings.rows", bundled: try bundled("settings.rows")).1, .userPrelude(skinFile))
        let locked = try bundled("settings.locked")
        XCTAssertEqual(resolver.resolve(id: "settings.locked", bundled: locked).1, .bundled)
        XCTAssertEqual(store.status(id: "pay.sheet"), .inactive)
        guard case let .userPreludeFallback(_, reason) = resolver.resolve(id: "player", bundled: try bundled("player")).1 else { return XCTFail("a refused screen keeps its reason") }
        XCTAssertTrue(reason.contains("host.logout"), reason)
        XCTAssertEqual(asked(), 0, "nothing lists or reads screen sources before the warm-up")
        XCTAssertEqual(counter.counts.main + counter.counts.background, before, "nothing compiles")

        store.refresh()
        XCTAssertTrue(store.waitUntilIdle())
        XCTAssertEqual(store.compiles, 0)
        let (again, againOrigin) = resolver.resolve(id: "settings.main", bundled: main)
        XCTAssertEqual(againOrigin, .userPrelude(skinFile))
        XCTAssertTrue(again.identityToken === document.identityToken, "the warm-up confirms the restored copy instead of replacing it")
        XCTAssertEqual(resolver.resolve(id: "player", bundled: try bundled("player")).1, .userPreludeFallback(skinFile, reason))
    }

    func testTheLaunchIndexFollowsTheSkinTheAbiAndTheKey() throws {
        activateSkin(inset: 23)
        defer { LoomScreenResolver.activeSkin = nil }
        _ = install(LoomUserPrelude())
        let main = try bundled("settings.main")

        activateSkin(inset: 16)
        let (changed, changedResolver, _) = relaunch()
        XCTAssertFalse(changed.isPrimed, "another skin never takes the previous skin's copies")
        XCTAssertEqual(changedResolver.resolve(id: "settings.main", bundled: main).1, .bundled)

        activateSkin(inset: 23)
        XCTAssertFalse(relaunch(abi: "abi-2").0.isPrimed, "a new app build compiles again")
        XCTAssertFalse(relaunch(signer: LoomOverrideSigner { Data(repeating: 9, count: 32) }).0.isPrimed, "an index signed with another key is ignored")
        XCTAssertTrue(relaunch().0.isPrimed)

        let index = cacheDirectory.appendingPathComponent(LoomUserPrelude.launchIndexName)
        var bytes = try Data(contentsOf: index)
        bytes[bytes.count - 2] ^= 1
        try bytes.write(to: index)
        XCTAssertFalse(relaunch().0.isPrimed, "a tampered index is never read")

        LoomScreenResolver.activeSkin = nil
        XCTAssertFalse(relaunch().0.isPrimed, "without a skin nothing is restored")
    }
}
