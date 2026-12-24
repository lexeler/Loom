@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class MediaPlayerTests: XCTestCase {
    private var onFrame: ((Screen) -> Void)?

    private func shot(_ body: String, steps: [String] = [], emitted: (([Value]) -> Void)? = nil, isActive: ((Double) -> Bool)? = nil, withManifest: Bool = true) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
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

    private func pictures(_ body: String, _ steps: [String], size: String = "200x60", _ look: (Screen) -> Void = { _ in }) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../media/fixtures").standardizedFileURL
        var names: [String: String] = [:]
        for (kind, file) in ["gif": "sample.gif", "video": "sample.webm", "webp": "clear-animated.webp", "lottie": "square.tgs", "still": "sample.png", "clip": "long.mp4"] {
            for copy in ["a", "b", "c"] {
                names["\(kind):\(copy)"] = copy + file
                try FileManager.default.copyItem(at: fixtures.appendingPathComponent(file), to: folder.appendingPathComponent(copy + file))
            }
        }
        try JSONEncoder().encode(names).write(to: folder.appendingPathComponent("media.json"))
        try Data(body.utf8).write(to: folder.appendingPathComponent("page.loom"))
        let picture = folder.appendingPathComponent("out.png")
        let options = try Options([folder.appendingPathComponent("page.loom").path, "--media", folder.appendingPathComponent("media.json").path, "--size", size] + steps + ["--shot", picture.path])
        let screen = try Screen(options)
        if let onFrame { screen.painter.glass.keyWindow = { [unowned screen] in onFrame(screen); return true } }
        XCTAssertTrue(try Desktop.run(screen, options))
        look(screen)
        return try Data(contentsOf: picture)
    }

    private func page(_ second: String, _ third: String, kind: String, flags: (String, String, String)) -> String {
        func media(_ name: String, _ flags: String) -> String { "Media(\"\(kind):\(name)\(flags)\").frame(width: 60, height: 45)" }
        return """
        state step = 0
        HStack(spacing: 5) {
            if step == 0 {
                \(media("a", ""))
                \(media("b", ""))
                \(media("c", ""))
            } else {
                \(media("a", flags.0))
                if step == 2 { \(media(second, flags.1)) }
                \(media(third, flags.2))
            }
        }.fillWidth().id("box").onTap { step += 1 }
        """
    }

    func testEveryCopyOfAPicturePlaysAtItsOwnTime() throws {
        let steps = ["--wait", "0.2", "--tap", "box", "--wait", "0.35", "--tap", "box", "--wait", "0.15", "--wait", "0.12"]
        for kind in ["gif", "video", "webp", "lottie"] {
            for flags in [("", "", ""), (":loop", ":once", ":paused"), (":from=1:to=2", "", ":still"), (":once", ":loop", ":last")] {
                let same = try pictures(page("a", "a", kind: kind, flags: flags), steps)
                XCTAssertEqual(same, try pictures(page("b", "c", kind: kind, flags: flags), steps), "\(kind) \(flags)")
            }
        }
    }

    func testACopyThatScrollsOutAndBackKeepsToItsOwnTime() throws {
        func rows(_ second: String) -> String {
            """
            ScrollView {
                LazyVStack(spacing: 0) {
                    for row in range(60) {
                        HStack(spacing: 5) {
                            if row == 0 { Media("gif:a").frame(width: 40, height: 30) }
                            if row == 1 { Media("gif:\(second):paused").frame(width: 40, height: 30) }
                            Text("Row \\(row)")
                        }.frame(height: 30)
                    }
                }
            }.fillWidth().fillHeight()
            """
        }
        for distance in ["45", "1200"] {
            let steps = ["--wait", "0.35", "--scroll", "100,30,0,-\(distance)", "--wait", "0.15", "--scroll", "100,30,0,\(distance)", "--wait", "0.35"]
            XCTAssertEqual(try pictures(rows("a"), steps), try pictures(rows("b"), steps), distance)
        }
    }

    func testAnElementThatBecomesAStillShowsTheStill() throws {
        func page(_ first: String) -> String {
            """
            state name = "\(first)"
            Media(name).frame(width: 60, height: 45).id("box").onTap { name = "still:a:paused" }
            """
        }
        let steps = ["--wait", "0.3", "--tap", "box", "--wait", "0.2"]
        XCTAssertEqual(try pictures(page("gif:a"), steps), try pictures(page("still:a:paused"), steps))
    }

    func testCopiesBeyondTheLimitShareTheClockOfTheFirstPicture() throws {
        let body = """
        state n = 0
        HStack(spacing: 1) {
            for i in range(40) { if n > i { Media("gif:a").frame(width: 10, height: 10) } }
        }.id("box").onTap { n += 1 }
        """
        var steps = ["--wait", "0.1"]
        for _ in 0..<40 { steps += ["--tap", "box", "--wait", "0.037"] }
        steps += ["--wait", "0.2"]
        var shown: [UInt32] = [], times: Set<Double> = [], copies = 0
        onFrame = { screen in
            let painter = screen.painter, players = painter.mediaPlayers.players.values
            copies = Set(players.compactMap(\.copy?.id)).count
            let base = players.compactMap(\.copy).first { $0.id == $0.picture }
            (shown, times) = ([], [])
            for e in players.filter({ $0.copy === base }).compactMap(\.element) {
                if let played = painter.mediaPlayers.show(e, "gif:a", base?.picture ?? 0, at: painter.time) { shown.append(played.id); times.insert(played.time) }
            }
        }
        defer { onFrame = nil }
        _ = try pictures(body, steps, size: "460x40")
        XCTAssertEqual(copies, 32)
        XCTAssertEqual(shown.count, 9)
        XCTAssertEqual(Set(shown).count, 1)
        XCTAssertEqual(times.count, 1)
    }

    func testACopyOfALongVideoGetsADecoderOnlyUpToTheLimit() throws {
        let body = """
        state n = 0
        HStack(spacing: 5) {
            for i in range(6) { if n > i { Media("clip:a").frame(width: 20, height: 20) } }
        }.id("box").onTap { n += 1 }
        """
        var steps = ["--wait", "0.1"]
        for _ in 0..<6 { steps += ["--tap", "box", "--wait", "0.13"] }
        var shown: [Int] = []
        _ = try pictures(body, steps) { shown = [$0.painter.mediaPlayers.players.count, Set($0.painter.mediaPlayers.players.values.compactMap(\.copy?.id)).count] }
        XCTAssertEqual(shown, [6, 4])
    }

    func testCopiesThatRunTogetherShareTheirPicture() throws {
        func copies(_ steps: [String]) throws -> [Int] {
            var shown: [Int] = []
            _ = try pictures("""
            state mode = 0
            HStack(spacing: 5) {
                Media("gif:a").frame(width: 40, height: 30)
                Media("gif:a").frame(width: 40, height: 30)
                if mode == 1 { Media("gif:a").frame(width: 40, height: 30) }
            }.id("box").onTap { mode += 1 }
            """, steps) {
                let players = $0.painter.mediaPlayers.players.values
                shown = [players.count, Set(players.compactMap(\.copy?.id)).count]
            }
            return shown
        }
        XCTAssertEqual(try copies([]), [2, 1])
        let late = ["--wait", "0.25", "--tap", "box", "--wait", "0.1"]
        XCTAssertEqual(try copies(late), [3, 2])
        XCTAssertEqual(try copies(late + ["--tap", "box", "--wait", "0.1", "--wait", "0.1"]), [2, 1])
    }
}
