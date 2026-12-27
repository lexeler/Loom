@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import LoomUI
import XCTest

final class MediaPlayerTests: XCTestCase {
    private func shot(_ body: String, steps: [String] = [], emitted: (([Value]) -> Void)? = nil, isActive: ((Double) -> Bool)? = nil, withManifest: Bool = true) throws -> Data {
        let folder = try temporaryFolder()
        var manifest: [String] = []
        if withManifest {
            let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../media/fixtures/sample.gif").standardizedFileURL
            try FileManager.default.copyItem(at: sample, to: folder.appendingPathComponent("wave.gif"))
            let media = folder.appendingPathComponent("media.json")
            try Data(#"{"gif:wave": "wave.gif"}"#.utf8).write(to: media)
            manifest = ["--media", media.path]
        }
        try Data(body.utf8).write(to: folder.appendingPathComponent("wave.loom"))
        let picture = folder.appendingPathComponent("out.png")
        let options = try Options([folder.appendingPathComponent("wave.loom").path] + manifest + ["--size", "100x80"] + steps + ["--shot", picture.path])
        let screen = try Screen(options)
        if let emitted { screen.emitted = { emitted($1); return true } }
        if let isActive { screen.painter.glass.keyWindow = { isActive(Desktop.ahead) } }
        defer { Desktop.ahead = 0 }
        XCTAssertTrue(try Desktop.run(screen, options))
        return try Data(contentsOf: picture)
    }

    private func wave(_ flags: String) -> String { "ZStack { Media(\"gif:wave\(flags)\").frame(width: 64, height: 48) }" }

    func testRegisteredLottieRendersWithoutAManifest() throws {
        let id = UUID().uuidString
        let source = LoomMediaData.source(id: id)
        let body = "ZStack { Media(\"\(source):still\").frame(width: 64, height: 48) }"
        defer { LoomMediaData.remove(id: id) }

        let missing = try shot(body, withManifest: false)
        LoomMediaData.register(lottie(color: "#FF0000"), id: id)
        let red = try shot(body, withManifest: false)
        XCTAssertNotEqual(red, missing)

        LoomMediaData.register(lottie(color: "#0000FF"), id: id)
        let blue = try shot(body, withManifest: false)
        XCTAssertNotEqual(blue, missing)
        XCTAssertNotEqual(blue, red)

        LoomMediaData.remove(id: id)
        XCTAssertEqual(try shot(body, withManifest: false), missing)
    }

    func testPlayersReadEveryFrameTimeAndKeepOnlyWhatIsShown() throws {
        let folder = try temporaryFolder()
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../media/fixtures").standardizedFileURL
        for name in ["anim_pin.json", "sample.gif"] {
            try FileManager.default.copyItem(at: fixtures.appendingPathComponent(name), to: folder.appendingPathComponent(name))
        }
        try Data(#"{"lottie:pin": "anim_pin.json", "gif:wave": "sample.gif"}"#.utf8).write(to: folder.appendingPathComponent("media.json"))
        try Data("state name = \"lottie:pin\"\nZStack { Media(name).frame(width: 64, height: 48) }.id(\"box\").onTap { name = \"gif:wave\" }".utf8).write(to: folder.appendingPathComponent("wave.loom"))
        func timelines(_ steps: [String]) throws -> [LoomMediaTimeline] {
            let options = try Options([folder.appendingPathComponent("wave.loom").path, "--media", folder.appendingPathComponent("media.json").path,
                                       "--size", "100x80"] + steps + ["--shot", folder.appendingPathComponent("out.png").path])
            let screen = try Screen(options)
            XCTAssertTrue(try Desktop.run(screen, options))
            return screen.painter.mediaPlayers.timelines.values.map(\.value)
        }
        let pin = try XCTUnwrap(timelines([]).first)
        XCTAssertEqual(pin.starts.count, 3600)
        XCTAssertEqual(pin.starts[1800], 30, accuracy: 1e-6)
        XCTAssertEqual(pin.duration, 60, accuracy: 1e-6)
        XCTAssertEqual(try timelines(["--tap", "box", "--wait", "1"]).map(\.starts), [[0, 0.1, 0.3, 0.6]])
    }

    func testALoopedPictureScrolledOutOfSightWaitsForItsReturn() throws {
        let page = "ScrollView { VStack(spacing: 0) { Media(\"gif:wave\").frame(width: 64, height: 48); Rect().frame(width: 64, height: 900) } }.scrollIndicators(false).frame(width: 100, height: 80)"
        let away = ["--scroll", "50,40,0,-600", "--wait", "0.01"], back = ["--scroll", "50,40,0,600", "--wait", "0.01"]
        let first = try shot(page), left = try shot(page, steps: ["--wait", "0.15"]), later = try shot(page, steps: ["--wait", "0.75"])
        XCTAssertNotEqual(left, first)
        XCTAssertNotEqual(left, later)
        XCTAssertEqual(try shot(page, steps: ["--wait", "0.15"] + away + ["--wait", "0.6"] + back), left)
        XCTAssertEqual(try shot(page, steps: ["--wait", "0.15"] + away + ["--wait", "0.6"] + back + ["--wait", "0.6"]), later)
    }

    func testReplacingAndRemovingRegisteredLottieInvalidatesTheOpenImage() throws {
        let images = try Images(icons: nil, media: nil)
        let id = UUID().uuidString
        let source = try XCTUnwrap(LoomMediaSource(LoomMediaData.source(id: id)))
        defer { LoomMediaData.remove(id: id) }

        XCTAssertNil(images.registeredPicture(source))
        LoomMediaData.register(lottie(color: "#FF0000"), id: id)
        let first = try XCTUnwrap(images.registeredPicture(source))
        XCTAssertEqual(images.registeredPicture(source)?.revision, first.revision)

        LoomMediaData.register(lottie(color: "#0000FF"), id: id)
        let second = try XCTUnwrap(images.registeredPicture(source))
        XCTAssertGreaterThan(second.revision, first.revision)

        LoomMediaData.remove(id: id)
        XCTAssertNil(images.registeredPicture(source))
    }

    func testReplacingASampledLottieUpdatesAnOpenWindow() throws {
        let id = UUID().uuidString
        let source = LoomMediaData.source(id: id)
        let body = """
        ZStack {
            Media("\(source):still").sampling("nearest").contentMode("stretch").frame(width: 64, height: 64)
                .onTap { emit("tap", "replace") }
        }
        """
        let steps = ["--wait", "0.1", "--click", "50,40", "--wait", "0.1"]
        let red = lottie(color: "#FF0000", frames: 1), blue = lottie(color: "#0000FF", frames: 1)
        defer { LoomMediaData.remove(id: id) }

        LoomMediaData.register(red, id: id)
        let initial = try shot(body, steps: steps, withManifest: false)
        var replacements = 0
        let replaced = try shot(body, steps: steps, emitted: { values in
            guard values.first?.text == "replace" else { return }
            replacements += 1
            LoomMediaData.register(blue, id: id)
        }, withManifest: false)
        let expected = try shot(body, steps: steps, withManifest: false)
        XCTAssertEqual(replacements, 1)
        XCTAssertNotEqual(initial, expected)
        XCTAssertEqual(replaced, expected)
    }

    private func lottie(color: String, frames: Int = 4) -> Data {
        Data(#"""
        {"v":"5.7.4","fr":24,"ip":0,"op":\#(frames),"w":8,"h":8,"layers":[
            {"ty":1,"ind":1,"sw":8,"sh":8,"sc":"\#(color)","ip":0,"op":\#(frames),"st":0,"sr":1,
             "ks":{"o":{"k":100},"r":{"k":0},"p":{"k":[0,0,0]},"a":{"k":[0,0,0]},"s":{"k":[100,100,100]}}}
        ]}
        """#.utf8)
    }

    func testFlagsPickTheFrameOfAnAnimation() throws {
        let first = try shot(wave(":still")), third = try shot(wave(":still:from=2"))
        XCTAssertNotEqual(first, third)
        XCTAssertNotEqual(first, try shot("ZStack { }"))
        XCTAssertEqual(try shot(wave(":manual"), steps: ["--wait", "0.4"]), first)
        XCTAssertEqual(try shot(wave(":from=0:to=2:play=1"), steps: ["--wait", "7.45"]), third)
        XCTAssertEqual(try shot(wave(":once"), steps: ["--wait", "7.05"]), try shot(wave(":still:from=3")))
    }

    func testTheElementHearsWhatThePlayerDoes() throws {
        var events: [String] = []
        let source = "ZStack { Media(\"gif:wave:from=1:to=2:at=2\").frame(width: 64, height: 48).onChange { emit(\"media\", newValue.event, newValue.frame) } }"
        _ = try shot(source, steps: ["--wait", "0.3", "--wait", "0.4", "--wait", "3"]) { events.append($0.map(\.text).joined(separator: " ")) }
        XCTAssertEqual(events.map { $0.split(separator: " ").first.map(String.init) ?? "" }, ["load", "frame", "end"])
        XCTAssertEqual(events.dropFirst(), ["frame 2", "end 2"])
    }

    func testALeavingElementHearsNothingFromItsPlayer() throws {
        let source = """
        state on = true
        ZStack {
            if on { Media("gif:wave:from=1:to=2:at=2").frame(width: 64, height: 48).onChange { emit("media", newValue.event) }.transition("|fade/9/linear") }
            Rect().frame(width: 100, height: 80).onTap { on = false }
        }
        """
        for (steps, expected) in [([], ["load", "frame", "end"]), (["--click", "50,40"], ["load"])] {
            var events: [String] = []
            _ = try shot(source, steps: steps + ["--wait", "0.3", "--wait", "0.4", "--wait", "3"]) { events.append($0.map(\.text).joined()) }
            XCTAssertEqual(events, expected)
        }
    }

    func testMediaStandsStillInAnInactiveWindowAndGoesOnAfterIt() throws {
        for flags in ["", ":loop"] {
            let away = ["--wait", "3.4", "--wait", "0.01", "--wait", "100.5"], first = try shot(wave(flags)), later = try shot(wave(flags), steps: ["--wait", "3.4"])
            XCTAssertNotEqual(first, later)
            XCTAssertEqual(try shot(wave(flags), steps: away, isActive: { $0 < 3.405 }), later)
            XCTAssertEqual(try shot(wave(flags), steps: away + ["--wait", "0.02"], isActive: { $0 < 3.405 || $0 > 103.92 }), later)
            XCTAssertEqual(try shot(wave(flags), steps: ["--wait", "3.4"], isActive: { _ in false }), first)
        }
    }

    func testAPlainNameLoopsAsBefore() throws {
        XCTAssertNil(MediaPlayers().source("photo"))
        XCTAssertEqual(MediaPlayers().source("gif:wave:tint")?.controlsPlayback, false)
        XCTAssertNotEqual(try shot(wave("")), try shot("ZStack { }"))
    }

    func testTheTintFlagPaintsAPictureInTheColourOfItsElement() throws {
        func media(_ flags: String, _ look: String = "") -> String { "ZStack { Media(\"gif:wave:paused\(flags)\")\(look).frame(width: 64, height: 48) }" }
        let own = try shot(media("")), red = try shot(media("", ".tint(\"#FF0000\")"))
        XCTAssertNotEqual(red, own)
        XCTAssertEqual(try shot(media(":tint", ".color(\"#FF0000\")")), red)
        XCTAssertEqual(try shot(media("", ".color(\"#FF0000\")")), own)
        XCTAssertEqual(try shot(media(":tint")), own)
        XCTAssertEqual(try shot("ZStack { Media(\"gif:wave:paused:tint\").frame(width: 64, height: 48) }.color(\"#FF0000\")"), own)
        XCTAssertEqual(try shot(media(":tint", ".color(\"#0000FF\").tint(\"#FF0000\")")), red)
        XCTAssertEqual(try shot(media(":tint", ".color(\"#FF0000\").opacity(0.5)")), try shot(media("", ".tint(\"#FF0000\").opacity(0.5)")))
        for theme in ["Day", "Night"] {
            XCTAssertEqual(try shot(media(":tint", ".color(.accent)"), steps: ["--theme", theme]), try shot(media("", ".tint(.accent)"), steps: ["--theme", theme]))
        }
    }

    func testTheTintFlagPaintsAPictureOfTheHost() throws {
        func picture(_ media: String, host: LoomHostView? = nil, layer: LoomHostedArtwork? = nil) throws -> [UInt8] {
            let pictures = try LoomHostPictures(size: CGSize(width: 20, height: 20), title: "")
            let page = LoomView(document: try LoomCompiler.compile(media + ".frame(width: 20, height: 20)"), frame: pictures.window.root.bounds,
                                media: { _, _ in host.map { LoomViewSlot($0) } }, layers: { _ in layer }, trust: .app)
            pictures.window.root.addSubview(page)
            let stage = try XCTUnwrap(page.surface as? Screen), id = loom_image_create()
            defer { loom_image_close(id) }
            XCTAssertTrue(loom_image_show(id, 1, 1, [0, 0, 255, 255], 4))
            stage.painter.images.host = { _, _ in HostPicture(id: id) }
            return try XCTUnwrap(pictures.picture(scale: 1)).pixels
        }
        let red = try picture("Media(\"app:badge\").tint(\"#FF0000\")")
        XCTAssertEqual(try picture("Media(\"app:badge:tint\").color(\"#FF0000\")"), red)
        XCTAssertNotEqual(try picture("Media(\"app:badge\").color(\"#FF0000\")"), red)
        for badge in ["Media(\"app:badge\")", "ZStack { Media(\"app:badge\") }.aboveNatives()"] {
            let host = LoomHostView(frame: .zero), layer = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
            host.layer?.addSublayer(layer)
            XCTAssertEqual(try picture(badge, host: host), try picture(badge), badge)
            XCTAssertEqual(try picture(badge, layer: LoomHostedArtwork()), try picture(badge), badge)
            layer.backgroundColor = .white
            XCTAssertEqual(try picture(badge, host: host), try picture("ZStack { }"), badge)
        }
    }

    func testATintChangesWhileItsPicturePlays() throws {
        func body(_ colour: String, _ tap: String = "") -> String {
            "state ink = \"\(colour)\"\nHStack(spacing: 0) { Media(\"gif:wave:tint\").color(ink).frame(width: 40, height: 30)\nMedia(\"gif:wave\").frame(width: 40, height: 30) }.id(\"box\")\(tap)"
        }
        let steps = ["--tap", "box", "--wait", "0.35"]
        let red = try shot(body("#FF0000", ".onTap { emit(\"none\") }"), steps: steps), blue = try shot(body("#0000FF", ".onTap { emit(\"none\") }"), steps: steps)
        XCTAssertNotEqual(red, blue)
        XCTAssertEqual(try shot(body("#FF0000", ".onTap { ink = \"#0000FF\" }"), steps: steps), blue)
    }

    func testRegisteredLottieTakesTheTintFlag() throws {
        let id = UUID().uuidString
        let source = LoomMediaData.source(id: id)
        defer { LoomMediaData.remove(id: id) }
        func picture(_ flags: String, _ look: String) throws -> Data {
            try shot("ZStack { Media(\"\(source):still\(flags)\")\(look).frame(width: 64, height: 48) }", withManifest: false)
        }
        LoomMediaData.register(lottie(color: "#0000FF"), id: id)
        let blue = try picture("", ""), tinted = try picture(":tint", ".color(\"#FF0000\")")
        LoomMediaData.register(lottie(color: "#FF0000"), id: id)
        XCTAssertNotEqual(tinted, blue)
        XCTAssertEqual(tinted, try picture("", ""))
    }
}
