@testable import LoomDesktop
@testable import LoomCore
import LoomCompiler
import XCTest

final class ShotTests: XCTestCase {
    private func shot(_ source: String, _ steps: [String] = [], reading name: String? = nil) throws -> (picture: Data, value: Value?) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appendingPathComponent("shot.loom"), picture = folder.appendingPathComponent("out.png")
        try Data(source.utf8).write(to: document)
        let options = try Options([document.path, "--size", "160x120"] + steps + ["--shot", picture.path])
        Shot.begin()
        defer {
            Shot.end()
            Desktop.ahead = 0
        }
        let screen = try Screen(options)
        XCTAssertTrue(try Desktop.run(screen, options))
        return (try Data(contentsOf: picture), name.flatMap { screen.runtime.value(of: $0) })
    }

    func testTimersOfADocumentFollowTheWaits() throws {
        let source = """
        import time
        state awake = 0
        state ticks = 0 from time.tick(200)
        Text("\\(awake) \\(ticks)").onAppear {
            await time.sleep(300)
            awake += 1
        }
        """
        let short = Array(repeating: ["--wait", "0.05"], count: 5).flatMap { $0 }
        XCTAssertEqual(try shot(source, short, reading: "awake").value?.asInt, 0)
        XCTAssertEqual(try shot(source, short, reading: "ticks").value?.asInt, 1)
        XCTAssertEqual(try shot(source, short + short, reading: "awake").value?.asInt, 1)
        XCTAssertEqual(try shot(source, short + short, reading: "ticks").value?.asInt, 2)
    }

    func testATickThatFallsBetweenFramesKeepsItsPace() throws {
        let frames = Array(repeating: ["--wait", "0.0166666667"], count: 48).flatMap { $0 }
        let ticks = try shot("import time\nstate ticks = 0 from time.tick(40)\nText(\"\\(ticks)\")", frames, reading: "ticks")
        XCTAssertEqual(ticks.value?.asInt, 20)
    }

    func testTheTimeoutOfAnAwaitFollowsTheWaits() throws {
        let source = """
        import time
        state late = 0
        Text("\\(late)").onAppear { try { await(timeout: 0.3) time.sleep(5000) } catch error { late += 1 } }
        """
        let steps = Array(repeating: ["--wait", "0.05"], count: 5).flatMap { $0 }
        XCTAssertEqual(try shot(source, steps, reading: "late").value?.asInt, 0)
        XCTAssertEqual(try shot(source, steps + steps, reading: "late").value?.asInt, 1)
    }

    func testTheDateOfAShotMovesWithTheWaits() throws {
        let source = """
        import time
        state first = 0 from time.now(1000, false)
        state now = 0 from time.now(1000)
        Text("\\(now - first)")
        """
        let steps = Array(repeating: ["--wait", "0.5"], count: 5).flatMap { $0 }
        let before = Date().timeIntervalSince1970
        let first = try XCTUnwrap(shot(source, steps, reading: "first").value?.asDouble)
        let now = try XCTUnwrap(shot(source, steps, reading: "now").value?.asDouble)
        XCTAssertEqual(now - first, 2, accuracy: 0.001)
        XCTAssertLessThan(abs(first - before), 3_600)
    }

    func testRandomMotionIsTheSameInEveryShot() throws {
        let steps = Array(repeating: ["--wait", "0.1"], count: 6).flatMap { $0 }
        let wave = "GlassWave(level: 1, max: 1.5, rest: 35, colors: [\"#33c659\", \"#0078ff\"], animated: true).frame(width: 160, height: 100)"
        XCTAssertEqual(try shot(wave, steps).picture, try shot(wave, steps).picture)
        XCTAssertNotEqual(try shot(wave, steps).picture, try shot(wave).picture)
        let timer = """
        import time
        state now = 0 from time.now(1000, false)
        FireTimer(deadline: now + 9, timeout: 10, colors: ["#ff3b30"]).frame(width: 100, height: 100)
        """
        XCTAssertEqual(try shot(timer, steps).picture, try shot(timer, steps).picture)
        XCTAssertNotEqual(try shot(timer, steps).picture, try shot(timer).picture)
    }

    func testTheClockOfAWindowRunsByItself() {
        Shot.begin()
        Shot.end()
        XCTAssertNil(LoomStandardLibrary.hostTime)
        let clock = Clock()
        clock.advance(to: 1)
        let before = Date().timeIntervalSince1970
        Thread.sleep(forTimeInterval: 0.02)
        XCTAssertGreaterThanOrEqual(clock.now, 1.019)
        XCTAssertGreaterThan(LoomStandardLibrary.date.timeIntervalSince1970, before)
    }
}
