#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class NativePlaybackTests: XCTestCase {
    private final class Player: LoomHostProvider, LoomNativePlaybackControl, LoomMediaPlaybackControl {
        var onPlaybackEvent: ((Value) -> Void)?
        var playsInBackgroundWindow = false
        var clipsToScrollViewport = true
        var changes: [Bool] = []

        let nativeHost: LoomHost = LoomHostView(frame: .zero)
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        func setPlayable(_ playable: Bool) { changes.append(playable) }
    }

    private let window = LoomViewWindow(size: CGSize(width: 200, height: 200))

    private func view(_ source: String, _ factory: @escaping LoomNativeControlFactory) throws -> LoomView {
        LoomView(document: try LoomCompiler.compile(source), frame: window.root.bounds, media: factory, trust: .app)
    }

    func testAHiddenViewRestsItsMediaUntilItIsShownAgain() throws {
        let player = Player()
        let view = try view("Media(\"one\").frame(width: 40, height: 30)") { _, _ in player }
        let holder = LoomHostView(frame: window.root.bounds)
        holder.addSubview(view)
        window.root.addSubview(holder)
        view.updateNow()
        XCTAssertEqual(player.changes, [true])
        holder.isHidden = true
        XCTAssertEqual(player.changes, [true, false])
        holder.isHidden = false
        XCTAssertEqual(player.changes, [true, false, true])
        view.isHidden = true
        XCTAssertEqual(player.changes, [true, false, true, false])
    }

    private func wait(seconds: Double) {
        let done = expectation(description: "time passes")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    func testMediaWaitsForAFastScrollToEndAndForADwellDuringASlowOne() throws {
        for distance in [CGFloat(5000), 0.5] {
            var players: [Player] = []
            let view = try view("""
            VStack {
                Media("one").frame(width: 40, height: 30)
                Media("two").frame(width: 40, height: 30)
            }
            """) { _, _ in
                players.append(Player())
                return players.last
            }
            window.root.addSubview(view)
            view.updateNow()
            view.pacesHostedStartsWhileScrolling = true
            view.setPlaybackActive(false)
            let now = LoomHostMotion.now()
            view.hostedPace.note(.zero, at: now)
            view.hostedPace.note(CGPoint(x: 0, y: distance), at: now + 0.01)
            view.setPlaybackActive(true)
            XCTAssertEqual(players.map(\.changes), [[true, false], [true, false]], "\(distance)")
            wait(seconds: 0.6)
            XCTAssertEqual(players.map(\.changes), [[true, false, true], [true, false, true]], "\(distance)")
            view.removeFromSuperview()
        }
    }

    func testPlaybackFollowsTheWindowAndThePauseRootWithoutRestartingOnLayout() throws {
        let first = Player(), second = Player()
        let view = try view("""
        VStack {
            VStack { Media("one").frame(width: 40, height: 30) }.id("panel")
            Media("two").frame(width: 40, height: 30)
        }
        """) { element, _ in element.style.image == "one" ? first : second }
        XCTAssertFalse(first.changes.contains(true))
        window.root.addSubview(view)
        view.updateNow()
        view.pausesWhenInactive = true
        view.inactivePauseRootId = "panel"
        window.isKeyWindow = false
        XCTAssertEqual(first.changes, [true, false])
        XCTAssertEqual(second.changes, [true])
        second.playsInBackgroundWindow = true
        view.inactivePauseRootId = nil
        XCTAssertEqual(second.changes, [true])
        view.setPlaybackActive(false)
        XCTAssertEqual(second.changes, [true, false])
        window.isKeyWindow = true
        view.setPlaybackActive(true)
        view.removeFromSuperview()
        XCTAssertEqual(first.changes, [true, false, true, false])
        XCTAssertEqual(second.changes, first.changes)
    }

    func testPlaybackEventsFollowTheMountedControlAndIgnoreRetiredCallbacks() throws {
        let first = Player(), next = Player()
        let view = try view("""
        state status = "idle"
        Media("clip").frame(width: 40, height: 30).onChange { status = newValue }
        """) { _, _ in first }
        window.root.addSubview(view)
        let old = try XCTUnwrap(first.onPlaybackEvent)
        old(.string("started"))
        XCTAssertEqual(view.runtime.value(of: "status"), .string("started"))
        view.media = { _, _ in next }
        XCTAssertEqual(first.changes, [true, false])
        XCTAssertEqual(next.changes, [true])
        let current = try XCTUnwrap(next.onPlaybackEvent)
        current(.string("finished"))
        old(.string("stale"))
        view.media = nil
        current(.string("removed"))
        XCTAssertEqual(view.runtime.value(of: "status"), .string("finished"))
        XCTAssertEqual(next.changes, [true, false])
    }

    func testReassigningTheSamePlayerTransfersEventsWithoutRestartingIt() throws {
        let player = Player()
        let view = try view("""
        state overlay = false
        state target = ""
        ZStack {
            Media("first").frame(width: 40, height: 30).onChange { target = "first" }
            if overlay { Media("second").frame(width: 40, height: 30).onChange { target = "second" } }
        }
        """) { _, _ in player }
        window.root.addSubview(view)
        let first = try XCTUnwrap(player.onPlaybackEvent)
        view.runtime.set("overlay", .bool(true))
        view.updateNow()
        let second = try XCTUnwrap(player.onPlaybackEvent)
        second(.string("ended"))
        first(.string("stale"))
        XCTAssertEqual(view.runtime.value(of: "target"), .string("second"))
        view.updateNow()
        XCTAssertEqual(player.changes, [true])
        view.media = nil
        XCTAssertEqual(player.changes, [true, false])
    }

    private final class Preview: LoomHostedArtwork, LoomHostedPlaybackLayer {
        var onPlaybackEvent: ((Value) -> Void)?
    }

    func testAddingAndRemovingTheLayerFactoryHandsOffPlaybackImmediately() throws {
        let player = Player(), preview = Preview()
        let view = try view("""
        state status = "idle"
        ZStack {
            Media("clip").fillWidth().fillHeight().id("clip").onChange { status = newValue }
        }.cornerRadius(7).clip()
        """) { _, _ in player }
        window.root.addSubview(view)
        let clip = try XCTUnwrap(view.element(id: "clip"))
        let native = try XCTUnwrap(view.nativeView(for: clip))
        XCTAssertEqual(native.cornerRadius, 7)
        let oldNative = try XCTUnwrap(player.onPlaybackEvent)
        view.hostedLayers = { _ in preview }
        XCTAssertNil(view.nativeView(for: clip))
        XCTAssertEqual(native.cornerRadius, 0)
        XCTAssertEqual(player.changes, [true, false])
        XCTAssertTrue(preview.isPlayable)
        let oldLayer = try XCTUnwrap(preview.onPlaybackEvent)
        oldLayer(.string("layer"))
        oldNative(.string("late"))
        XCTAssertEqual(view.runtime.value(of: "status"), .string("layer"))

        view.hostedLayers = nil
        XCTAssertNil(preview.attachedHost)
        XCTAssertFalse(preview.isPlayable)
        XCTAssertTrue(view.nativeView(for: clip) === player.nativeHost)
        XCTAssertEqual(native.cornerRadius, 7)
        XCTAssertEqual(player.changes, [true, false, true])
        player.onPlaybackEvent?(.string("native"))
        oldLayer(.string("late"))
        XCTAssertEqual(view.runtime.value(of: "status"), .string("native"))
    }

    func testChangingTheFilterOnlyMovesTheAffectedPlayersAndRoutesEachMediaOnce() throws {
        let a = Player(), b = Player(), c = Player()
        let first = Preview(), second = Preview()
        let view = try view("""
        VStack {
            Media("a").frame(width: 40, height: 30)
            Media("b").frame(width: 40, height: 30)
            Media("c").frame(width: 40, height: 30)
        }
        """) { element, _ in ["a": a, "b": b, "c": c][element.style.image] }
        window.root.addSubview(view)
        view.hostedLayerFilter = { $0.style.image == "a" }
        view.hostedLayers = { $0.style.image == "a" ? first : second }
        XCTAssertTrue(first.isPlayable)
        XCTAssertEqual(a.changes, [true, false])
        var visits: [String] = []
        view.hostedLayerFilter = {
            visits.append($0.style.image)
            return $0.style.image == "b"
        }
        XCTAssertEqual(visits, ["a", "b", "c"])
        XCTAssertNil(first.attachedHost)
        XCTAssertTrue(second.isPlayable)
        XCTAssertEqual(a.changes, [true, false, true])
        XCTAssertEqual(b.changes, [true, false])
        XCTAssertEqual(c.changes, [true])
        visits.removeAll()
        view.updateNow()
        XCTAssertEqual(visits, ["a", "b", "c"])
        XCTAssertEqual(c.changes, [true])
    }

    func testReorderingNativeMediaWithAnInsertionAndARemovalKeepsTheOtherPlayers() throws {
        var made: [String] = []
        let a = Player(), b = Player(), c = Player(), d = Player()
        let players = ["a": a, "b": b, "c": c, "d": d]
        let view = try view("""
        state rows = ["a", "b", "c"]
        VStack {
            for row in rows key row { Media(row).frame(width: 40, height: 30).id(row) }
        }
        """) { element, _ in
            made.append(element.style.image)
            return players[element.style.image]
        }
        window.root.addSubview(view)
        let removed = try XCTUnwrap(view.element(id: "b"))
        view.runtime.set("rows", .list([.string("c"), .string("d"), .string("a")]))
        view.updateNow()
        XCTAssertEqual(made, ["a", "b", "c", "d"])
        XCTAssertNil(view.nativeView(for: removed))
        XCTAssertEqual(b.changes, [true, false])
        XCTAssertEqual(a.changes, [true])
        XCTAssertEqual(c.changes, [true])
        XCTAssertEqual(d.changes, [true])
    }

    func testAPlayerClippedByAScrollViewRunsOnlyWhileInView() throws {
        let player = Player()
        let view = try view("""
        VStack(spacing: 0) {
            Rect().frame(width: 50, height: 80)
            ScrollView {
                VStack(spacing: 0) {
                    Media("clip").frame(width: 40, height: 30)
                    Rect().frame(width: 40, height: 220)
                }
            }.frame(width: 50, height: 60).id("feed")
        }
        """) { _, _ in player }
        window.root.addSubview(view)
        XCTAssertEqual(player.changes, [true])
        XCTAssertTrue(view.scroll(id: "feed", toOffset: 50, animated: false))
        view.updateNow()
        XCTAssertTrue(view.visibleRect.intersects(player.nativeHost.frame))
        XCTAssertEqual(player.changes, [true, false])
        player.clipsToScrollViewport = false
        view.updateNow()
        XCTAssertEqual(player.changes, [true, false, true])
        player.clipsToScrollViewport = true
        view.updateNow()
        view.scroll(id: "feed", toOffset: 0, animated: false)
        view.updateNow()
        XCTAssertEqual(player.changes, [true, false, true, false, true])
    }
}
#endif
