import Foundation
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class VideoEncoderTests: XCTestCase {
    private let side = 128
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-video-\(UUID().uuidString)")
    private let programs = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
    private var output: URL { folder.appendingPathComponent("видео.mp4") }
    private var exists: Bool { FileManager.default.fileExists(atPath: output.path) }

    private var installed: String? {
        programs.split(separator: ":").map { "\($0)/ffmpeg" }.first(where: FileManager.default.isExecutableFile)
    }

    override func setUpWithError() throws {
        try XCTSkipIf(installed == nil, "needs ffmpeg")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        setenv("PATH", programs, 1)
        try? FileManager.default.removeItem(at: folder)
    }

    private func image(_ index: Int, side: Int? = nil) throws -> PlatformImage {
        let side = side ?? self.side
        let color = index.isMultiple(of: 2) ? [220, 40, 40, 255] : [40, 40, 220, 255] as [UInt8]
        let pixels = PlatformPixels(premultipliedRGBA: Data((0 ..< side * side).flatMap { _ in color }))
        return try XCTUnwrap(PlatformImage(width: side, height: side, pixels: pixels))
    }

    private func time(_ ticks: Int64) -> PlatformVideoTime { PlatformVideoTime(ticks: ticks, timescale: 10)! }

    private func clip(_ count: Int) throws -> [PlatformVideoEncodingFrame] {
        try (0 ..< count).map { .image(try image($0), time(Int64($0))) } + [.finished(time(Int64(count)))]
    }

    private func encoder(width: Int? = nil, codec: PlatformVideoEncoderConfiguration.Codec = .h264) -> PlatformVideoEncoder? {
        let idle = LinuxIdleTime(isWaylandSession: false, mutter: { nil }, screenSaver: { nil })
        let platform = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle)
        return PlatformVideoEncoderConfiguration(output: output, width: width ?? side, height: side, codec: codec, bitRate: 1_000_000, keyFrameInterval: 3)
            .flatMap(platform.makeVideoEncoder)
    }

    private func export(_ frames: [PlatformVideoEncodingFrame], codec: PlatformVideoEncoderConfiguration.Codec = .h264, stopAt stop: Int = .max) throws -> (success: Bool, asked: Int) {
        let queue = DispatchQueue(label: "frames"), done = expectation(description: "completed")
        var asked = 0, checks = 0, result = false
        let encoder = try XCTUnwrap(encoder(codec: codec))
        encoder.start(on: queue, cancelled: {
            checks += 1
            return checks >= stop
        }, next: {
            dispatchPrecondition(condition: .onQueue(queue))
            defer { asked += 1 }
            return asked < frames.count ? frames[asked] : .failed
        }, completed: { success in
            dispatchPrecondition(condition: .onQueue(queue))
            result = success
            done.fulfill()
        })
        wait(for: [done], timeout: 60)
        encoder.cancel()
        return queue.sync { (result, asked) }
    }

    private func install(_ script: String) throws {
        let real = try XCTUnwrap(installed)
        let program = folder.appendingPathComponent("ffmpeg")
        try "#!/bin/sh\n\(script.replacingOccurrences(of: "REAL", with: real))\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        setenv("PATH", "\(folder.path):\(programs)", 1)
    }

    func testAClipIsWrittenFrameByFrame() throws {
        for (codec, tag) in [(PlatformVideoEncoderConfiguration.Codec.h264, "avc1"), (.hevc, "hvc1")] {
            let result = try export(clip(10), codec: codec)
            XCTAssertTrue(result.success)
            XCTAssertEqual(result.asked, 11)
            let file = try Data(contentsOf: output)
            XCTAssertEqual(file[4 ..< 8], Data("ftyp".utf8))
            XCTAssertNotNil(file.range(of: Data(tag.utf8)))
            try FileManager.default.removeItem(at: output)
        }
    }

    func testABrokenSequenceLeavesNoFile() throws {
        let first = PlatformVideoEncodingFrame.image(try image(0), time(0)), second = PlatformVideoEncodingFrame.image(try image(1), time(1))
        let broken: [[PlatformVideoEncodingFrame]] = [
            [], [.failed], [.finished(time(1))], [first, .failed], [first, second, .failed], [first, .finished(time(0))],
            [first, second, .image(try image(2), time(1)), .finished(time(9))], [first, second, .image(try image(2, side: 64), time(2)), .finished(time(9))],
            [.image(try image(0, side: 64), time(0)), .finished(time(1))],
        ]
        for (index, frames) in broken.enumerated() {
            XCTAssertFalse(try export(frames).success, "\(index)")
            XCTAssertFalse(exists, "\(index)")
        }
    }

    func testACancelledExportLeavesNoFile() throws {
        for (check, asked) in [(1, 0), (2, 1), (8, 4), (22, 11), (23, 11)] {
            let result = try export(clip(10), stopAt: check)
            XCTAssertFalse(result.success)
            XCTAssertEqual(result.asked, asked)
            XCTAssertFalse(exists)
        }
    }

    func testCancelAnswersOnceAndBeforeTheStartNever() throws {
        let queue = DispatchQueue(label: "frames"), picture = try image(0)
        let encoder = try XCTUnwrap(encoder()), done = expectation(description: "completed")
        var index: Int64 = -1
        encoder.start(on: queue, cancelled: { false }, next: {
            index += 1
            if index == 5 { encoder.cancel() }
            return .image(picture, self.time(index))
        }, completed: {
            XCTAssertFalse($0)
            done.fulfill()
        })
        wait(for: [done], timeout: 60)
        XCTAssertFalse(exists)
        let unused = try XCTUnwrap(self.encoder())
        unused.cancel()
        unused.start(on: queue, cancelled: { false }, next: { XCTFail("asked"); return .failed }, completed: { _ in XCTFail("answered") })
        queue.sync {}
    }

    func testAReleasedEncoderStops() throws {
        let queue = DispatchQueue(label: "frames"), picture = try image(0), asked = expectation(description: "asked")
        asked.assertForOverFulfill = false
        var encoder = self.encoder(), index: Int64 = -1
        encoder?.start(on: queue, cancelled: { false }, next: {
            index += 1
            if index == 3 { asked.fulfill() }
            return .image(picture, self.time(index))
        }, completed: { _ in XCTFail("answered") })
        wait(for: [asked], timeout: 60)
        encoder = nil
        queue.sync {}
        XCTAssertFalse(exists)
    }

    func testWithoutAWorkingEncoderThereIsNone() throws {
        XCTAssertNil(encoder(width: 127))
        try install("exec REAL \"$@\"")
        XCTAssertNotNil(encoder())
        for script in ["exit 1", "for option; do [ \"$option\" = libx264 ] && exit 1; done; exec REAL \"$@\"", "cat > /dev/null"] {
            try install(script)
            XCTAssertNil(encoder(), script)
        }
        for seconds in [2, 3] {
            try install("cat > /dev/null; for path; do :; done; exec REAL -f lavfi -i color=size=128x128:duration=\(seconds) -y \"$path\"")
            XCTAssertEqual(encoder() != nil, seconds == 3)
        }
        setenv("PATH", folder.appendingPathComponent("empty").path, 1)
        XCTAssertNil(encoder())
        XCTAssertFalse(exists)
    }

    func testAProgramThatHangsInTheTrialGivesNoEncoder() throws {
        try install("echo $$ >> \"$0.tried\"\nexec sleep 600")
        let started = Date()
        XCTAssertNil(encoder(width: 1_280))
        XCTAssertLessThan(Date().timeIntervalSince(started), 15)
        let tried = try String(contentsOf: folder.appendingPathComponent("ffmpeg.tried"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(tried.count, 1)
        XCTAssertEqual(kill(try XCTUnwrap(pid_t(tried[0])), 0), -1)
    }

    func testAProgramThatBreaksOffFailsTheExport() throws {
        let trial = "[ -e \"$0.tried\" ] || { : > \"$0.tried\"; exec REAL \"$@\"; }"
        for end in ["exit 1", "head -c 70000 > /dev/null; exit 1", "cat > /dev/null; exit 1", "head -c 70000 > /dev/null; kill -9 $$"] {
            try install("\(trial)\n\(end)")
            XCTAssertFalse(try export(clip(10)).success, end)
            XCTAssertFalse(exists, end)
            try FileManager.default.removeItem(at: folder.appendingPathComponent("ffmpeg.tried"))
        }
    }

    func testCancelEndsAProgramThatHangs() throws {
        try install("[ -e \"$0.tried\" ] || { : > \"$0.tried\"; exec REAL \"$@\"; }\necho $$ > \"$0.tried\"\nexec sleep 600")
        let queue = DispatchQueue(label: "frames"), picture = try image(0), done = expectation(description: "completed")
        let encoder = try XCTUnwrap(encoder())
        var index: Int64 = -1
        encoder.start(on: queue, cancelled: { false }, next: {
            index += 1
            return .image(picture, self.time(index))
        }, completed: {
            XCTAssertFalse($0)
            done.fulfill()
        })
        let tried = folder.appendingPathComponent("ffmpeg.tried"), limit = Date(timeIntervalSinceNow: 20)
        var process: pid_t?
        while process == nil, Date() < limit {
            Thread.sleep(forTimeInterval: 0.02)
            process = (try? String(contentsOf: tried, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        Thread.sleep(forTimeInterval: 0.2)
        queue.suspend()
        encoder.cancel()
        XCTAssertFalse(exists)
        XCTAssertEqual(kill(try XCTUnwrap(process), 0), -1)
        queue.resume()
        wait(for: [done], timeout: 10)
    }
}
