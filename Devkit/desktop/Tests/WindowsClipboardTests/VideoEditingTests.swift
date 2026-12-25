#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import XCTest
@testable import WindowsClipboard

final class VideoEditingTests: XCTestCase {
    private static let colors: [[UInt8]] = [[200, 30, 30], [30, 160, 60], [40, 60, 210], [250, 250, 250]]
    private static let size = CGSize(width: 320, height: 192)
    private let platform = WindowsPlatform(FakeOwner())
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-video-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func time(_ seconds: Double) -> PlatformVideoTime { PlatformVideoTime(seconds: seconds, timescale: 1000)! }

    private func film() throws -> URL {
        let url = folder.appendingPathComponent("film.mp4"), (width, height) = (Int(Self.size.width), Int(Self.size.height))
        let pixels: [UInt8] = (0 ..< width * height).flatMap { at -> [UInt8] in Self.colors[(at % width < width / 2 ? 0 : 1) + (at / width < height / 2 ? 0 : 2)] + [255] }
        let image = try XCTUnwrap(PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(pixels))))
        let configuration = try XCTUnwrap(PlatformVideoEncoderConfiguration(output: url, width: width, height: height, codec: .h264, bitRate: 1_000_000, keyFrameInterval: 5))
        let done = expectation(description: "film"), encoder = try XCTUnwrap(platform.makeVideoEncoder(configuration))
        var index = 0
        encoder.start(on: DispatchQueue(label: "film"), cancelled: { false }, next: {
            defer { index += 1 }
            return index < 20 ? .image(image, PlatformVideoTime(ticks: Int64(index), timescale: 10)!) : .finished(PlatformVideoTime(ticks: 20, timescale: 10)!)
        }, completed: {
            XCTAssertTrue($0)
            done.fulfill()
        })
        wait(for: [done], timeout: 60)
        return url
    }

    private func corners(_ image: PlatformImage?) throws -> [Int] {
        let image = try XCTUnwrap(image), pixels = try XCTUnwrap(image.pixels(width: image.width, height: image.height, colorSpace: .sRGB)).premultipliedRGBA
        return [(1, 1), (3, 1), (1, 3), (3, 3)].map { x, y in
            let start = pixels.startIndex + (image.height * y / 4 * image.width + image.width * x / 4) * 4, found = pixels[start ..< start + 3]
            func distance(_ color: [UInt8]) -> Int { zip(found, color).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } }
            return Self.colors.indices.min { distance(Self.colors[$0]) < distance(Self.colors[$1]) }!
        }
    }

    private func export(_ session: PlatformVideoEditSession, _ composition: AnyObject, to url: URL, from start: Double, to end: Double, cancels: Bool = false) throws -> (success: Bool, export: PlatformVideoFileExport) {
        let request = try XCTUnwrap(PlatformVideoFileExportRequest(asset: session.nativeAsset, composition: composition, output: url, start: start, end: end, maximumBytes: 2 << 20))
        let export = try XCTUnwrap(platform.makeVideoFileExport(request)), done = expectation(description: "export")
        var result = false
        XCTAssertEqual(export.progress, 0)
        XCTAssertNil(export.duration)
        export.start {
            result = $0
            done.fulfill()
        }
        if cancels { export.cancel() }
        wait(for: [done], timeout: 60)
        return (result, export)
    }

    func testAnEditedAvatarIsCutAndTrimmedLikeItsThumbnail() throws {
        let session = try XCTUnwrap(platform.makeVideoEditSession(url: film()))
        XCTAssertEqual(session.duration, 2, accuracy: 0.001)
        XCTAssertEqual(session.naturalSize, Self.size)
        XCTAssertEqual(session.transform, .identity)
        XCTAssertEqual(try corners(session.thumbnail(composition: XCTUnwrap(session.composition(size: Self.size, transform: .identity)), time: time(1), maximumSize: .zero)), [0, 1, 2, 3])
        let transform = AffineTransform(m11: 1.5, m12: 0, m21: 0, m22: 1.5, tX: -240, tY: -48)
        let composition = try XCTUnwrap(session.composition(size: CGSize(width: 192, height: 192), transform: transform))
        XCTAssertTrue(session.configurePlayback(composition: composition))
        let still = try XCTUnwrap(session.thumbnail(composition: composition, time: time(1), maximumSize: CGSize(width: 96, height: 96)))
        XCTAssertEqual([still.width, still.height], [96, 96])
        XCTAssertEqual(try corners(still), [1, 1, 3, 3])
        let url = folder.appendingPathComponent("avatar.mp4"), result = try export(session, composition, to: url, from: 0.5, to: 1.5)
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.export.progress, 1)
        XCTAssertEqual(try XCTUnwrap(result.export.duration), 1, accuracy: 0.034)
        let avatar = try XCTUnwrap(platform.makeVideoEditSession(url: url))
        XCTAssertEqual(avatar.naturalSize, CGSize(width: 192, height: 192))
        XCTAssertEqual(try corners(avatar.thumbnail(composition: XCTUnwrap(avatar.composition(size: avatar.naturalSize, transform: .identity)), time: time(0.5), maximumSize: .zero)), [1, 1, 3, 3])
    }

    func testTurnsAndMirrorsAreKeptAndOtherTransformsAreRefused() throws {
        let session = try XCTUnwrap(platform.makeVideoEditSession(url: film())), (width, height) = (Self.size.width, Self.size.height)
        let turned: [(AffineTransform, CGSize, [Int])] = [
            (AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: height, tY: 0), CGSize(width: height, height: width), [2, 0, 3, 1]),
            (AffineTransform(m11: -1, m12: 0, m21: 0, m22: -1, tX: width, tY: height), Self.size, [3, 2, 1, 0]),
            (AffineTransform(m11: 0, m12: -1, m21: 1, m22: 0, tX: 0, tY: width), CGSize(width: height, height: width), [1, 3, 0, 2]),
            (AffineTransform(m11: -1, m12: 0, m21: 0, m22: 1, tX: width, tY: 0), Self.size, [1, 0, 3, 2]),
            (AffineTransform(m11: 0, m12: 1, m21: 1, m22: 0, tX: 0, tY: 0), CGSize(width: height, height: width), [0, 2, 1, 3]),
        ]
        for (transform, size, wanted) in turned {
            let composition = try XCTUnwrap(session.composition(size: size, transform: transform))
            XCTAssertEqual(try corners(session.thumbnail(composition: composition, time: time(0), maximumSize: .zero)), wanted)
        }
        XCTAssertNil(session.composition(size: Self.size, transform: AffineTransform(rotationByDegrees: 10)))
        XCTAssertNil(session.composition(size: Self.size, transform: AffineTransform(translationByX: 40, byY: 0)))
        XCTAssertNil(session.composition(size: Self.size, transform: AffineTransform(scale: 0)))
        XCTAssertNil(session.composition(size: .zero, transform: .identity))
        XCTAssertNil(session.composition(size: CGSize(width: 320_000, height: 192_000), transform: AffineTransform(scale: 1000)))
    }

    func testAStoppedExportLeavesNoFileAndAnEditSessionNeedsAVideo() throws {
        let session = try XCTUnwrap(platform.makeVideoEditSession(url: film())), url = folder.appendingPathComponent("stopped.mp4")
        let composition = try XCTUnwrap(session.composition(size: session.naturalSize, transform: session.transform))
        XCTAssertFalse(try export(session, composition, to: url, from: 0, to: 2, cancels: true).success)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let odd = try XCTUnwrap(session.composition(size: CGSize(width: 101, height: 60), transform: AffineTransform(scale: 0.5)))
        XCTAssertNil(try platform.makeVideoFileExport(XCTUnwrap(PlatformVideoFileExportRequest(asset: session.nativeAsset, composition: odd, output: url, start: 0, end: 1, maximumBytes: 1000))))
        try Data("no video".utf8).write(to: url)
        XCTAssertNil(platform.makeVideoEditSession(url: url))
        XCTAssertNil(platform.makeVideoEditSession(url: folder.appendingPathComponent("missing.mp4")))
    }

    func testPlaybackRunsFromTheChosenTimeToItsEnd() throws {
        let session = try XCTUnwrap(platform.makeVideoEditSession(url: film())), ended = expectation(description: "ended")
        session.seek(time: time(0.5), end: time(0.7))
        var times: [Double] = []
        session.play(progress: { times.append($0) }, ended: {
            dispatchPrecondition(condition: .onQueue(.main))
            ended.fulfill()
        })
        wait(for: [ended], timeout: 10)
        XCTAssertGreaterThan(try XCTUnwrap(times.first), 0.5)
        XCTAssertEqual(times.last, 0.7)
        XCTAssertEqual(times, times.sorted())
        session.seek(time: time(0), end: time(2))
        session.play(progress: { _ in session.stop() }, ended: { XCTFail("A stopped video ended") })
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
    }
}
#endif
