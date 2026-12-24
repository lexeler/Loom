#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import XCTest
@testable import WindowsClipboard

final class VideoEncoderTests: XCTestCase {
    private let side = 128
    private var output: URL!

    override func setUp() {
        output = FileManager.default.temporaryDirectory.appendingPathComponent("loom-video-\(UUID().uuidString).mp4")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: output) }

    private func image(_ index: Int, side: Int? = nil) throws -> PlatformImage {
        let side = side ?? self.side
        let color = index.isMultiple(of: 2) ? [220, 40, 40, 255] : [40, 40, 220, 255] as [UInt8]
        let pixels = PlatformPixels(premultipliedRGBA: Data((0 ..< side * side).flatMap { _ in color }))
        return try XCTUnwrap(PlatformImage(width: side, height: side, pixels: pixels))
    }

    private func time(_ ticks: Int64, _ timescale: Int32 = 10) -> PlatformVideoTime { PlatformVideoTime(ticks: ticks, timescale: timescale)! }

    private func encoder(width: Int? = nil) -> PlatformVideoEncoder? {
        PlatformVideoEncoderConfiguration(output: output, width: width ?? side, height: side, codec: .h264, bitRate: 1_000_000, keyFrameInterval: 3)
            .flatMap(WindowsPlatform(FakeOwner()).makeVideoEncoder)
    }

    private func export(_ frames: [PlatformVideoEncodingFrame], stopAfter limit: Int = .max) throws -> (success: Bool, asked: Int) {
        let queue = DispatchQueue(label: "frames"), done = expectation(description: "completed")
        done.assertForOverFulfill = true
        var asked = 0, result = false
        let encoder = try XCTUnwrap(encoder())
        encoder.start(on: queue, cancelled: { asked >= limit }, next: {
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

    private var exists: Bool { FileManager.default.fileExists(atPath: output.path) }

    func testAClipIsWrittenFrameByFrame() throws {
        let frames = try (0 ..< 10).map { PlatformVideoEncodingFrame.image(try image($0), time(Int64($0))) } + [.finished(time(10))]
        let result = try export(frames)
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.asked, 11)
        let file = try Data(contentsOf: output)
        XCTAssertEqual(file[4 ..< 8], Data("ftyp".utf8))
        XCTAssertGreaterThan(file.count, 1_000)
    }

    func testAPictureCanStayForTheWholeClip() throws {
        XCTAssertTrue(try export([.image(try image(0), time(0)), .finished(time(5))]).success)
        XCTAssertTrue(exists)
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
        let frames = try (0 ..< 10).map { PlatformVideoEncodingFrame.image(try image($0), time(Int64($0))) } + [.finished(time(10))]
        for limit in [0, 1, 4, 11] {
            let result = try export(frames, stopAfter: limit)
            XCTAssertFalse(result.success)
            XCTAssertEqual(result.asked, limit)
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
        let limit = Date(timeIntervalSinceNow: 30)
        while exists, Date() < limit { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertFalse(exists)
    }

    func testWindowsNeedsEvenSizes() {
        XCTAssertNil(encoder(width: 127))
        XCTAssertNotNil(encoder())
    }
}
#endif
