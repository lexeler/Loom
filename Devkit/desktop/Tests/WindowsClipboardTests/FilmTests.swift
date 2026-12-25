#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import XCTest
@testable import WindowsClipboard

final class FilmTests: XCTestCase {
    private final class Surface: PlatformVideoSurface {
        private let lock = NSLock()
        private var shown: [UInt8?] = []

        var shades: [UInt8?] { lock.withLock { shown } }
        func show(_ frame: PlatformVideoFrame) { lock.withLock { shown.append(frame.planes[frame.width * frame.height / 2 + frame.width / 2]) } }
        func clear() { lock.withLock { shown.append(nil) } }
    }

    private static func shade(_ index: Int) -> UInt8 { UInt8(40 + index / 3 * 10) }

    private func film(frames: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-film-\(UUID().uuidString).mp4")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        func frame(_ index: Int) throws -> PlatformVideoFrame {
            let luma = [UInt8](repeating: Self.shade(index), count: 320 * 240), chroma = [UInt8](repeating: 128, count: 320 * 240 / 2)
            return try XCTUnwrap(PlatformVideoFrame(width: 320, height: 240, planes: luma + chroma))
        }
        let writer = try XCTUnwrap(HostMovieWriter(url, PlatformMovieFormat(try frame(0), soundRate: 48_000)))
        for index in 0 ..< frames {
            XCTAssertEqual(writer.append(try frame(index), at: try XCTUnwrap(PlatformVideoTime(ticks: Int64(index), timescale: 30))), .written)
            XCTAssertEqual(writer.append(sound: [UInt8](repeating: 0, count: 3_200)), .written)
        }
        let done = expectation(description: "written")
        writer.finish(at: try XCTUnwrap(PlatformVideoTime(ticks: Int64(frames), timescale: 30))) {
            XCTAssertTrue($0)
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        return url
    }

    private func wait(_ what: String, until isDone: @escaping () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 20)
        while !isDone(), Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)) }
        XCTAssertTrue(isDone(), what)
    }

    func testAFilmPlaysToTheForwardEndAndSeeksToAFrame() throws {
        let surface = Surface(), url = try film(frames: 60)
        let player = PortableMediaPlayer(surface: surface) { HostFilm($0, $1, $2, $3) }
        player.isMuted = true
        var ends = 0, times: [Double] = []
        let end = player.observeDidPlayToEnd { ends += 1 }, clock = player.observePeriodicTime(interval: 0.1) { times.append($0) }
        player.load(.url(url))
        player.setForwardEndTime(1)
        player.play()
        wait("the forward end") { ends == 1 }
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.currentTime, 1)
        XCTAssertGreaterThan(times.count, 6)
        XCTAssertEqual(times, times.sorted())
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertEqual(Int(try XCTUnwrap(surface.shades.last ?? nil)), Int(Self.shade(30)), accuracy: 12)
        for index in [5, 40, 13] {
            var isDone: Bool?
            player.seek(to: (Double(index) + 0.5) / 30, tolerance: 0) { isDone = $0 }
            wait("the seek") { isDone != nil }
            XCTAssertEqual(isDone, true)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            XCTAssertEqual(Int(try XCTUnwrap(surface.shades.last ?? nil)), Int(Self.shade(index)), accuracy: 2, "\(index)")
        }
        player.setForwardEndTime(nil)
        player.play()
        wait("the end") { ends == 2 }
        XCTAssertEqual(player.currentTime, 2, accuracy: 0.05)
        player.clear()
        XCTAssertEqual(surface.shades.last, .some(nil))
        end.cancel()
        clock.cancel()
    }

    func testALoopStaysInItsRange() throws {
        let surface = Surface()
        let loop = PortableLoopingVideoPlayer(url: try film(frames: 60), range: PlatformMediaRange(start: 0.5, duration: 0.5), surface: surface) { HostFilm($0, $1, $2, $3) }
        loop.play()
        func turns() -> Int {
            let shades = surface.shades.compactMap { $0 }
            return zip(shades, shades.dropFirst()).filter { $1 + 20 < $0 }.count
        }
        wait("three turns") { turns() >= 3 }
        loop.invalidate()
        let count = surface.shades.count
        let shades = surface.shades.compactMap { $0 }.drop { $0 < Self.shade(15) - 2 }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(shades.min()), Self.shade(15) - 2)
        XCTAssertLessThanOrEqual(try XCTUnwrap(shades.max()), Self.shade(30) + 12)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        XCTAssertEqual(surface.shades.count, count)
    }

    func testAFileThatIsNoFilmFails() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-film-\(UUID().uuidString).mp4")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try Data("no film".utf8).write(to: url)
        for file in [url, url.appendingPathExtension("missing")] {
            let player = PortableMediaPlayer(surface: Surface()) { HostFilm($0, $1, $2, $3) }
            player.load(.url(file))
            var answers: [Bool] = []
            player.seek(to: 1, tolerance: 0) { answers.append($0) }
            player.play()
            wait("the failure") { !answers.isEmpty }
            XCTAssertEqual(answers, [false])
            XCTAssertFalse(player.isPlaying)
        }
        XCTAssertNil(HostFilm(try XCTUnwrap(URL(string: "https://example.com/a.mp4")), Surface(), .main) { _ in })
    }
}
#endif
