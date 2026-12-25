#if LOOM_PORTABLE
import Foundation
@testable import LoomAudio
@testable import LoomDesktop
@testable import LoomRenderer
import XCTest

final class SoundFilesTests: XCTestCase {
    private final class Device: LoomAudioDevice {
        weak var mixer: LoomAudioMixer?
        var isRendering = false

        func start() -> Bool {
            isRendering = true
            return true
        }

        func pause() { isRendering = false }

        func loudest(blocks: Int = 30) -> Float {
            var loudest: Float = 0
            for _ in 0..<blocks {
                var block = [Float](repeating: 0, count: 960)
                mixer?.render(into: &block)
                loudest = max(loudest, block.max() ?? 0)
            }
            return loudest
        }
    }

    private let size = CGSize(width: 300, height: 100)
    private let device = Device()
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var messages: [String] = []
    private let lock = NSLock()

    private var said: [String] {
        lock.lock()
        defer { lock.unlock() }
        return messages
    }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        LoomAudio.install()
        LoomAudioMixer.makeDevice = { [device] mixer in
            device.mixer = mixer
            return device
        }
        LoomAudioEngine.shared = LoomAudioEngine(offline: false)
        Log.record = { [weak self] text in
            guard let self else { return }
            lock.lock()
            messages.append(text)
            lock.unlock()
        }
    }

    override func tearDownWithError() throws {
        Log.record = nil
        Desktop.screen = nil
        LoomAudioMixer.makeDevice = nil
        try FileManager.default.removeItem(at: folder)
    }

    private func write(_ text: String, to name: String) throws { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }

    private func wave(_ level: Int16, seconds: Double = 0.2) -> Data {
        let samples = [Int16](repeating: level, count: Int(seconds * 8000))
        func bytes(_ values: [Int], _ width: Int) -> Data { Data(values.flatMap { value in (0..<width).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }) }
        let format = bytes([16], 4) + bytes([1, 1], 2) + bytes([8000, 16000], 4) + bytes([2, 16], 2)
        return Data("RIFF".utf8) + bytes([samples.count * 2 + 36], 4) + Data("WAVEfmt ".utf8) + format + Data("data".utf8) + bytes([samples.count * 2], 4) + bytes(samples.map(Int.init), 2)
    }

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../media/fixtures/" + name).standardizedFileURL)
    }

    private func show(_ body: String, _ arguments: [String] = []) throws -> Screen {
        try write(body, to: "screen.loom")
        let screen = try Screen(Options([folder.appendingPathComponent("screen.loom").path] + arguments))
        Desktop.screen = screen
        screen.clock.uptime = { 0 }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func tap(_ screen: Screen, _ index: Int) {
        let point = CGPoint(x: 50 + index * 100, y: 50)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 0.1)
    }

    private func payload(_ sounds: SoundFiles?, _ name: String) -> Data? {
        let done = expectation(description: name)
        var payload: Data?
        sounds?.loadAudioPayload(named: name) {
            payload = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return payload
    }

    private func buttons(_ names: [String]) -> String {
        "import audio\nHStack(spacing: 0) {\n" + names.map { "Rect().frame(width: 100, height: 100).onTap { audio.play(\"\($0)\") }" }.joined(separator: "\n") + "\n}"
    }

    func testADocumentPlaysItsOwnSoundsFromTheManifestBesideIt() throws {
        let sounds = folder.appendingPathComponent("sounds")
        try FileManager.default.createDirectory(at: sounds, withIntermediateDirectories: true)
        try wave(8192).write(to: sounds.appendingPathComponent("a.wav"))
        try fixture("tone.m4a").write(to: sounds.appendingPathComponent("b.m4a"))
        try fixture("tone.caf").write(to: sounds.appendingPathComponent("c.caf"))
        try write(#"{"ding":"a.wav","song":"./b.m4a","bell":"c.caf"}"#, to: "sounds/sounds.json")
        let screen = try show(buttons(["ding", "song", "bell"]))
        for name in ["ding", "song", "bell"] { XCTAssertNotNil(payload(screen.options?.sounds, name), name) }
        for index in 0..<3 {
            XCTAssertEqual(device.loudest(), 0)
            tap(screen, index)
            XCTAssertGreaterThan(device.loudest(), 0.2, "\(index)")
        }
        XCTAssertEqual(said, [])
        XCTAssertTrue(try XCTUnwrap(screen.options?.sibling("screen")).sounds === screen.options?.sounds)
    }

    func testAMissingAndADamagedFileAreNamedAndTheRestPlays() throws {
        try wave(8192).write(to: folder.appendingPathComponent("good.wav"))
        try Data(wave(8192).prefix(60)).write(to: folder.appendingPathComponent("cut.wav"))
        try write(#"{"good":"good.wav","cut":"cut.wav","gone":"gone.wav"}"#, to: "map.json")
        let screen = try show(buttons(["cut", "gone", "good"]), ["--sounds", folder.appendingPathComponent("map.json").path])
        for name in ["cut", "gone"] { XCTAssertNil(payload(screen.options?.sounds, name), name) }
        XCTAssertNotNil(payload(screen.options?.sounds, "good"))
        tap(screen, 0)
        tap(screen, 1)
        XCTAssertEqual(device.loudest(), 0)
        tap(screen, 2)
        XCTAssertGreaterThan(device.loudest(), 0.2)
        XCTAssertEqual(said.count, 2)
        for name in ["cut", "gone"] { XCTAssertEqual(said.filter { $0.hasPrefix("no sound for \"\(name)\": ") && $0.contains(name + ".wav") }.count, 1, name) }
    }

    func testAnUnknownNameIsReportedOnce() throws {
        try write("{}", to: "map.json")
        let name = "unknown-\(UUID().uuidString)"
        let screen = try show(buttons([name, name, "builtin:blip"]), ["--sounds", folder.appendingPathComponent("map.json").path])
        for index in [0, 1, 0] { tap(screen, index) }
        XCTAssertEqual(said, ["no sound \"\(name)\""])
        tap(screen, 2)
        XCTAssertGreaterThan(device.loudest(), 0.1)
    }

    func testAnotherFileOfTheSameNameDoesNotStopTheScreen() throws {
        let sounds = folder.appendingPathComponent("assets/sounds")
        try FileManager.default.createDirectory(at: sounds, withIntermediateDirectories: true)
        for text in [#"{"sprites":[{"file":"a.wav","start":0}]}"#, #"["a.wav"]"#, "not JSON", "", #"{"builtin:coin":"a.wav"}"#] {
            messages = []
            try write(text, to: "assets/sounds/sounds.json")
            let screen = try show(buttons(["builtin:blip", "builtin:blip", "builtin:blip"]))
            XCTAssertNil(screen.options?.sounds, text)
            tap(screen, 0)
            XCTAssertGreaterThan(device.loudest(), 0.1, text)
            XCTAssertLessThanOrEqual(said.count, 1, text)
            XCTAssertThrowsError(try Options([folder.appendingPathComponent("screen.loom").path, "--sounds", sounds.appendingPathComponent("sounds.json").path]), text)
        }
    }

    func testAnUnusableFileThatWasFoundIsReportedOnce() throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sounds"), withIntermediateDirectories: true)
        try write("[]", to: "sounds/sounds.json")
        let screen = try show("Text(\"quiet\")")
        XCTAssertNil(try XCTUnwrap(screen.options?.sibling("screen")).sounds)
        XCTAssertEqual(said.count, 1)
        XCTAssertTrue(said[0].hasPrefix("no own sounds: ") && said[0].contains("sounds.json"), said[0])
    }

    func testAFolderNamesItsFilesWithAndWithoutTheExtension() throws {
        for name in ["jump.wav", "hit.wav", ".hidden.wav", "notes.txt"] { try wave(8192).write(to: folder.appendingPathComponent(name)) }
        try fixture("tone.caf").write(to: folder.appendingPathComponent("hit.caf"))
        let aiff = try XCTUnwrap(Data(base64Encoded: "Rk9STQAAAGBBSUZDRlZFUgAAAASigFFAQ09NTQAAABgAAgAAAAgAEEANrEQAAAAAAAB0d29zAABTU05EAAAAKAAAAAAAAAAA2PDY8Pff6UEWzvmS550J4waMGjQle9xl9krsthU5/Qc="))
        for name in ["old.aiff", "older.aif", "small.aifc"] { try aiff.write(to: folder.appendingPathComponent(name)) }
        for name in ["bell.ogg", "ring.oga"] { try fixture("tone.ogg").write(to: folder.appendingPathComponent(name)) }
        let sounds = try SoundFiles(folder)
        for name in ["jump", "jump.wav", "hit.wav", "hit.caf", "old", "older", "small.aifc", "bell", "ring"] {
            XCTAssertNotNil(payload(sounds, name), name)
            XCTAssertNotNil(sounds.audioPayloadData(named: name), name)
        }
        for name in ["hit", ".hidden", "notes", "notes.txt"] { XCTAssertNil(payload(sounds, name), name) }
    }

    func testALoopStartsWhenItsFileIsDecodedAndNothingWaitsForIt() throws {
        try fixture("tone.m4a").write(to: folder.appendingPathComponent("tone.m4a"))
        let screen = try show("Rect().frame(width: 100, height: 100).sound(\"tone\", loop: true)", ["--sounds", folder.path])
        XCTAssertEqual(screen.sound?.session.stats.plays, 0)
        XCTAssertNotNil(payload(screen.options?.sounds, "tone"))
        XCTAssertEqual(screen.sound?.session.stats.plays, 1)
        XCTAssertGreaterThan(device.loudest(), 0.2)
    }

    func testAFileThatWasFoundNamesOnlyFilesOfItsFolder() throws {
        let sounds = folder.appendingPathComponent("sounds"), outside = folder.appendingPathComponent("a.wav")
        try FileManager.default.createDirectory(at: sounds.appendingPathComponent("more"), withIntermediateDirectories: true)
        for file in [outside, sounds.appendingPathComponent("more/b.wav")] { try wave(8192).write(to: file) }
        var paths = ["../a.wav", outside.path, "more/../../a.wav"]
        #if !os(Windows)
        paths.append("link.wav")
        try FileManager.default.createSymbolicLink(at: sounds.appendingPathComponent("link.wav"), withDestinationURL: outside)
        #endif
        let map = sounds.appendingPathComponent("sounds.json")
        for path in paths {
            try JSONEncoder().encode(["ding": path]).write(to: map)
            XCTAssertNil(SoundFiles.found(map), path)
            XCTAssertNotNil(payload(try SoundFiles(map), "ding"), path)
        }
        XCTAssertEqual(said.count, 1)
        try JSONEncoder().encode(["ding": "more/../more/b.wav"]).write(to: map)
        XCTAssertNotNil(payload(SoundFiles.found(map), "ding"))
    }

    func testAnotherRateSaysWhatIsAllowed() throws {
        var fast = wave(8192)
        fast.replaceSubrange(24..<28, with: [0, 0x77, 1, 0])
        fast.replaceSubrange(28..<32, with: [0, 0xEE, 2, 0])
        try fast.write(to: folder.appendingPathComponent("fast.wav"))
        XCTAssertNil(payload(try SoundFiles(folder), "fast"))
        XCTAssertTrue(said.count == 1 && said[0].contains("8 to 48 kHz"), "\(said)")
    }

    func testNamesThatCouldNeverPlayAreRefused() throws {
        for name in ["builtin:coin", "", ".ding", "a/b", "a\\\\b", String(repeating: "a", count: 201)] {
            try write("{\"\(name)\":\"a.wav\"}", to: "map.json")
            XCTAssertThrowsError(try SoundFiles(folder.appendingPathComponent("map.json")), name)
        }
        try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: (0...SoundFiles.mostFiles).map { ("s\($0)", "a\($0).wav") })).write(to: folder.appendingPathComponent("map.json"))
        XCTAssertThrowsError(try SoundFiles(folder.appendingPathComponent("map.json")))
        XCTAssertThrowsError(try SoundFiles(folder.appendingPathComponent("absent.json")))
    }

    func testDecodedSoundIsLimitedInAll() throws {
        for (name, seconds) in [("short", 1.0), ("long", 14), ("longer", 20)] { try wave(8192, seconds: seconds).write(to: folder.appendingPathComponent(name + ".wav")) }
        let sounds = try SoundFiles(folder, mostBytes: 1 << 20)
        XCTAssertNotNil(payload(sounds, "short"))
        XCTAssertNotNil(payload(sounds, "long"))
        XCTAssertNil(payload(sounds, "longer"))
        XCTAssertEqual(said.filter { $0.contains("\"longer\", \"longer.wav\"") && $0.contains("1 MiB") }.count, 1)
    }
}
#endif
