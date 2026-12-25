#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import XCTest

final class HostedLayerPlaybackTests: XCTestCase {
    private final class Player: LoomLayerProvider, LoomHostedPlaybackLayer {
        let nativeContent: LoomHostLayer = SimpleLayer()
        let playsMedia = true
        var playsInBackgroundWindow = false
        var playbackVisibleAncestorID: String?
        var onPlaybackEvent: ((Value) -> Void)?
        var changes: [Bool] = []
        var endsOnPause = false
        var isPlayable: Bool { changes.last == true }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
        func setPlayable(_ playable: Bool) {
            changes.append(playable)
            if !playable, endsOnPause { onPlaybackEvent?(.string("end")) }
        }
    }

    private let window = LoomViewWindow(size: CGSize(width: 200, height: 200))

    private func view(_ source: String, in shown: LoomViewWindow? = nil, layers: @escaping LoomHostedLayerFactory) throws -> LoomView {
        LoomView(document: try LoomCompiler.compile(source), frame: (shown ?? window).root.bounds, layers: layers, trust: .app)
    }

    func testAPlayerStartsWhenItsWindowIsShownLaterWithoutAScroll() throws {
        let player = Player()
        let later = LoomViewWindow(size: CGSize(width: 200, height: 200))
        later.isVisible = false
        let view = try view("""
        ScrollView {
            VStack(spacing: 0) { Media("tile").frame(width: 20, height: 20) }
        }.fillHeight()
        """, in: later) { _ in player }
        later.root.addSubview(view)
        view.updateNow()
        XCTAssertFalse(player.isPlayable)
        later.isVisible = true
        XCTAssertTrue(player.isPlayable)
        later.isVisible = false
        XCTAssertFalse(player.isPlayable)
        later.isVisible = true
        XCTAssertTrue(player.isPlayable)
    }

    func testOnePixelOfTheNamedRowStartsItsPreviewEvenWithoutKeyFocus() throws {
        let preview = Player()
        preview.playbackVisibleAncestorID = "row"
        let missing = Player()
        missing.playbackVisibleAncestorID = "other"
        let view = try view("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 100, height: 220).id("other")
                HStack {
                    Rect().frame(width: 20, height: 60)
                    Media("preview").frame(width: 20, height: 20).id("tile")
                    Media("missing").frame(width: 20, height: 20)
                }.id("row")
                Rect().frame(width: 100, height: 200)
            }
        }.fillHeight().id("feed")
        """) { $0.style.image == "preview" ? preview : missing }
        window.root.addSubview(view)
        XCTAssertFalse(preview.isPlayable)
        XCTAssertFalse(missing.isPlayable)
        view.pausesWhenInactive = true
        window.isKeyWindow = false
        let feed = try XCTUnwrap(view.element(id: "feed"))
        let tile = try XCTUnwrap(view.element(id: "tile"))
        func scroll(_ y: CGFloat) {
            view.scroll(feed, toOffset: y, animated: false)
            view.updateNow()
        }
        scroll(20)
        XCTAssertFalse(preview.isPlayable)
        scroll(21)
        XCTAssertGreaterThan(view.rect(of: tile).minY, view.rect(of: feed).maxY)
        XCTAssertTrue(preview.isPlayable)
        preview.changes.removeAll()
        view.updateNow()
        XCTAssertEqual(preview.changes, [true])
        XCTAssertFalse(missing.isPlayable)
        scroll(20)
        XCTAssertFalse(preview.isPlayable)
        scroll(21)
        XCTAssertTrue(preview.isPlayable)
        view.removeFromSuperview()
        XCTAssertFalse(preview.isPlayable)
    }

    func testBackgroundOptInDoesNotBypassTheScrollClipOrThePlaybackSwitch() throws {
        let player = Player()
        player.playsInBackgroundWindow = true
        let view = try view("""
        VStack(spacing: 0) {
            Rect().frame(width: 60, height: 80)
            ScrollView {
                VStack(spacing: 0) {
                    Media("preview").frame(width: 40, height: 30).id("tile")
                    Rect().frame(width: 40, height: 180)
                }
            }.frame(width: 60, height: 60).id("feed")
        }
        """) { _ in player }
        window.root.addSubview(view)
        player.changes.removeAll()
        view.pausesWhenInactive = true
        window.isKeyWindow = false
        view.updateNow()
        XCTAssertTrue(player.changes.isEmpty)
        let tile = try XCTUnwrap(view.element(id: "tile"))
        XCTAssertTrue(view.scroll(id: "feed", toOffset: 30, animated: false))
        view.updateNow()
        XCTAssertTrue(view.visibleRect.intersects(view.rect(of: tile)))
        XCTAssertEqual(player.changes, [false])
        XCTAssertTrue(view.scroll(id: "feed", toOffset: 29, animated: false))
        view.updateNow()
        view.setPlaybackActive(false)
        view.setPlaybackActive(true)
        view.playsHostedLayers = false
        XCTAssertEqual(player.changes, [false, true, false, true, false])
    }

    func testNamedRowIsClippedByTheInnerStripAndByTheWindow() throws {
        let player = LoomHostedArtwork(visibleAncestor: "row")
        let view = try view("""
        VStack {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    Rect().frame(width: 60, height: 40)
                    ZStack { Media("preview").frame(width: 40, height: 40) }.id("row")
                }
            }.frame(width: 60, height: 40).id("strip")
        }
        """) { _ in player }
        window.root.addSubview(view)
        let strip = try XCTUnwrap(view.element(id: "strip"))
        XCTAssertFalse(player.isPlayable)
        view.scroll(strip, byX: 1)
        view.updateNow()
        XCTAssertTrue(player.isPlayable)
        window.isVisible = false
        view.updateNow()
        XCTAssertFalse(player.isPlayable)
        window.isVisible = true
        view.updateNow()
        XCTAssertTrue(player.isPlayable)
        view.scroll(strip, byX: -1)
        view.updateNow()
        XCTAssertFalse(player.isPlayable)
    }

    func testInsertingAndRemovingAPreviewKeepsTheOtherPlayer() throws {
        var made: [Player] = []
        let view = try view("""
        state expanded = false
        VStack {
            if expanded { Media("extra").frame(width: 30, height: 30) }
            Media("kept").frame(width: 30, height: 30)
        }
        """) { _ in
            let player = Player()
            made.append(player)
            return player
        }
        window.root.addSubview(view)
        let kept = try XCTUnwrap(made.first)
        kept.changes.removeAll()
        view.runtime.set("expanded", .bool(true))
        view.updateNow()
        XCTAssertEqual(made.count, 2)
        let extra = try XCTUnwrap(made.last)
        XCTAssertTrue(extra.isPlayable)
        view.runtime.set("expanded", .bool(false))
        view.updateNow()
        XCTAssertFalse(extra.isPlayable)
        XCTAssertEqual(made.count, 2)
        XCTAssertTrue(kept.changes.isEmpty)
    }

    private func tileGrid(_ layers: @escaping LoomHostedLayerFactory) throws -> LoomView {
        try view("""
        VStack(spacing: 0) {
            for i in range(64) key i { Media("tile\\(i)").frame(width: 2, height: 2) }
        }
        """, layers: layers)
    }

    func testContentLookupFollowsTheLayerWhenAnotherViewTakesIt() throws {
        let shared = Player()
        let grid = try tileGrid { $0.style.image == "tile42" ? shared : Player() }
        let tiles = grid.elements { $0.kind == .media }
        XCTAssertEqual(tiles.count, 64)
        let tile = try XCTUnwrap(tiles.first { $0.style.image == "tile42" })
        XCTAssertTrue(tiles.reversed().allSatisfy(grid.hostsContent))
        let other = try view("Media(\"other\")") { _ in shared }
        let moved = try XCTUnwrap(other.elements { $0.kind == .media }.first)
        XCTAssertFalse(grid.hostsContent(of: tile))
        XCTAssertFalse(grid.hostsContent(of: moved))
        XCTAssertTrue(other.hostsContent(of: moved))
        grid.updateNow()
        XCTAssertTrue(tiles.allSatisfy(grid.hostsContent))
        XCTAssertFalse(other.hostsContent(of: moved))
    }

    func testContentLookupTracksFilteredAndNativeTilesAcrossUpdates() throws {
        let grid = try tileGrid { _ in Player() }
        let tiles = grid.elements { $0.kind == .media }
        let first = try XCTUnwrap(tiles.first), last = try XCTUnwrap(tiles.last)
        grid.hostedLayerFilter = { $0 !== first }
        XCTAssertTrue(tiles.dropFirst().reversed().allSatisfy(grid.hostsContent))
        XCTAssertFalse(grid.hostsContent(of: first))
        grid.hostedLayerFilter = { $0 !== last }
        XCTAssertFalse(grid.hostsContent(of: last))
        XCTAssertTrue(tiles.dropLast().reversed().allSatisfy(grid.hostsContent))
        XCTAssertTrue(grid.hostsContent(of: first))
        let nearEnd = try XCTUnwrap(tiles.dropLast(2).last)
        XCTAssertTrue(grid.hostsContent(of: nearEnd))
        let kept = Set(tiles.prefix(20).map(ObjectIdentifier.init))
        grid.hostedLayerFilter = { kept.contains(ObjectIdentifier($0)) }
        XCTAssertFalse(grid.hostsContent(of: nearEnd))
        XCTAssertTrue(tiles.prefix(20).allSatisfy(grid.hostsContent))
        let small = Set(tiles.prefix(8).map(ObjectIdentifier.init))
        grid.hostedLayerFilter = { small.contains(ObjectIdentifier($0)) }
        XCTAssertTrue(tiles.prefix(8).allSatisfy(grid.hostsContent))
        XCTAssertFalse(tiles.dropFirst(8).contains(where: grid.hostsContent))
        grid.hostedLayerFilter = nil
        XCTAssertTrue(tiles.reversed().allSatisfy(grid.hostsContent))
        grid.hostedLayerFilter = { kept.contains(ObjectIdentifier($0)) }
        grid.media = { _, _ in LoomViewSlot(LoomHostView(frame: .zero)) }
        XCTAssertTrue(grid.hostsContent(of: last))
        grid.media = nil
        grid.hostedLayers = nil
        XCTAssertFalse(tiles.contains(where: grid.hostsContent))
    }

    func testReusedPlayerIgnoresEventsFromItsOldMount() throws {
        let player = Player()
        let view = try view("""
        state status = "idle"
        state replaces = false
        ZStack {
            if replaces {
                Media("second").frame(width: 30, height: 30).onChange { status = "second" }
            } else {
                Media("first").frame(width: 30, height: 30).id("old").onChange { status = "first" }
            }
        }
        """) { _ in player }
        window.root.addSubview(view)
        let retired = try XCTUnwrap(view.element(id: "old"))
        let old = try XCTUnwrap(player.onPlaybackEvent)
        player.changes.removeAll()
        view.runtime.set("replaces", .bool(true))
        view.updateNow()
        XCTAssertTrue(player.changes.isEmpty)
        let current = try XCTUnwrap(player.onPlaybackEvent)
        current(.string("end"))
        withExtendedLifetime(retired) { old(.string("late")) }
        XCTAssertEqual(view.runtime.value(of: "status"), .string("second"))
        view.runtime.set("status", .string("idle"))
        player.endsOnPause = true
        view.hostedLayers = nil
        XCTAssertEqual(view.runtime.value(of: "status"), .string("idle"))
        current(.string("late"))
        XCTAssertEqual(view.runtime.value(of: "status"), .string("idle"))
        XCTAssertEqual(player.changes, [false])
    }
}
#endif
