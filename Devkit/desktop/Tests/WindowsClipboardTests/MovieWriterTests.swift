#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class MovieWriterTests: XCTestCase {
    private final class Source: WindowsCaptureSource {
        func audioEndpoints(_ flow: WindowsAudioFlow) -> [WindowsAudioEndpoint] {
            flow == .capture ? [WindowsAudioEndpoint(id: "microphone", name: "Microphone", state: WindowsAudioEndpoint.active)] : []
        }

        func communicationsEndpoint(_ flow: WindowsAudioFlow) -> String? { nil }
        func cameras() -> [WindowsCamera] { [WindowsCamera(link: "camera#{1}", name: "Camera")] }
        func observeDeviceChanges(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private final class Microphone: WindowsMicrophoneHost, WindowsMicrophoneSource {
        let sampleRate = 48_000
        private(set) var isOpen = false
        private var ready: () -> Void = {}
        private var pending = 0

        func open(endpoint: String?, ready: @escaping () -> Void) -> Result<WindowsMicrophoneSource, WindowsMicrophoneFailure> {
            (self.ready, isOpen) = (ready, true)
            return .success(self)
        }

        func hear() {
            pending += 1
            ready()
        }

        func read() -> WindowsMicrophoneReply {
            guard pending > 0 else { return .nothing }
            pending -= 1
            return .sound((0 ..< 1_600).flatMap { index -> [UInt8] in
                let sample = UInt16(bitPattern: Int16(sin(Double(index) * 0.0576) * 8_000))
                return [UInt8(truncatingIfNeeded: sample), UInt8(sample >> 8)]
            })
        }

        func close() { isOpen = false }
    }

    private let queue = DispatchQueue(label: "movie-writer-tests")
    private let permissions = HeadlessCapturePermissions(statuses: [.video: .granted, .audio: .granted])

    private func frame(width: Int = 320, height: Int = 240, look: PlatformVideoFrame.Look = .init()) throws -> PlatformVideoFrame {
        let luma = [UInt8](repeating: 120, count: width * height), chroma = [UInt8](repeating: 160, count: PlatformVideoFrame.bytes(width: width, height: height) - luma.count)
        return try XCTUnwrap(PlatformVideoFrame(width: width, height: height, look: look, planes: luma + chroma))
    }

    private func writer(_ frame: PlatformVideoFrame, soundRate: Int? = nil) -> (url: URL, writer: PlatformMovieWriter?) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-movie-\(UUID().uuidString).mp4")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return (url, HostMovieWriter(url, PlatformMovieFormat(frame, soundRate: soundRate)))
    }

    private func time(_ index: Int64) -> PlatformVideoTime { PlatformVideoTime(ticks: index, timescale: 30)! }

    private func finish(_ writer: PlatformMovieWriter, at end: Int64) -> Bool {
        let done = expectation(description: "finished")
        done.assertForOverFulfill = true
        var result = false
        writer.finish(at: time(end)) {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        return result
    }

    private func contains(_ name: String, _ url: URL) throws -> Bool { try Data(contentsOf: url).range(of: Data(name.utf8)) != nil }

    func testAStoryIsRecordedWithItsSound() throws {
        let microphone = Microphone(), session = try XCTUnwrap(HeadlessCameraSession(width: 320, height: 240, permissions: permissions))
        let layer = HiddenPreview()
        let camera = PortableStoryCamera(previewLayer: layer, surface: layer, devices: WindowsCaptureDevices(source: Source(), microphone: microphone),
                                         permissions: permissions, makeSession: { _ in session }, makePhoto: { CameraStill($0)?.jpeg(Platform.current) })
        let recorder = PortableCameraRecorder(queue: queue, makeWriter: HostMovieWriter.init)
        let finished = expectation(description: "recorded")
        var movie: (url: URL?, seconds: Double) = (nil, 0)
        recorder.onFinished = {
            movie = ($0, $1)
            finished.fulfill()
        }
        XCTAssertTrue(queue.sync {
            camera.configure(preferredDeviceID: nil, allowsAudio: true, recordsVideoNote: true) { recorder.install(in: camera.captureSession, allowsAudio: true) }
            return camera.startRunning()
        })
        XCTAssertTrue(microphone.isOpen)
        queue.sync { recorder.record(maximumDuration: 60) }
        for index in 0 ..< 30 {
            session.tick(timestampNanoseconds: Int64(index) * 33_333_333)
            Thread.sleep(forTimeInterval: 0.03)
            queue.sync(execute: microphone.hear)
        }
        queue.sync { recorder.stop() }
        wait(for: [finished], timeout: 60)
        queue.sync { camera.stopRunning() }
        XCTAssertFalse(microphone.isOpen)
        let url = try XCTUnwrap(movie.url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertGreaterThan(movie.seconds, 0.85)
        XCTAssertTrue(try contains("avc1", url))
        XCTAssertTrue(try contains("mp4a", url))
    }

    func testAWriterAnswersForEveryFrame() throws {
        let frame = try frame(), (url, opened) = writer(frame)
        let writer = try XCTUnwrap(opened)
        for index in 0 ..< 10 as Range<Int64> { XCTAssertEqual(writer.append(frame, at: time(index)), .written) }
        XCTAssertEqual(writer.append(frame, at: time(9)), .failed)
        XCTAssertEqual(writer.append(try self.frame(width: 160), at: time(10)), .failed)
        XCTAssertEqual(writer.append(sound: [0, 0]), .failed)
        XCTAssertTrue(finish(writer, at: 10))
        XCTAssertTrue(try contains("avc1", url))
        XCTAssertFalse(try contains("mp4a", url))
        XCTAssertEqual(writer.append(frame, at: time(20)), .failed)
        XCTAssertTrue(finish(writer, at: 20))
    }

    func testACancelledOrForgottenWriterLeavesNoFile() throws {
        let frame = try frame()
        let (url, opened) = writer(frame, soundRate: 48_000)
        let cancelled = try XCTUnwrap(opened)
        XCTAssertEqual(cancelled.append(frame, at: time(0)), .written)
        cancelled.cancel()
        XCTAssertFalse(finish(cancelled, at: 1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNil(writer(try self.frame(width: 5, height: 4)).writer)
        XCTAssertNil(HostMovieWriter(URL(string: "https://example.com/a.mp4")!, PlatformMovieFormat(frame)))
    }

    func testARoundVideoMessageIsRecordedPausedJoinedAndTrimmed() throws {
        let microphone = Microphone(), session = try XCTUnwrap(HeadlessCameraSession(width: 640, height: 480, permissions: permissions))
        let movies = PortableVideoMessageMovies(makeLayer: { HiddenPreview() }, devices: WindowsCaptureDevices(source: Source(), microphone: microphone), permissions: permissions,
                                                makeSession: { _ in session }, makeWriter: HostMovieWriter.init, join: HostMovieJoin.start)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-round-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let files = ["first", "second", "whole", "part"].map { folder.appendingPathComponent("\($0).mp4") }
        var events: [PlatformVideoMessageEvent] = []
        let capture = movies.capture(videoKilobits: 1000, audioKilobits: 64, on: queue, decoration: { nil }, notify: { events.append($0) })
        XCTAssertEqual(capture.side, 300)
        var time: Int64 = 0
        func run(_ seconds: Double) {
            let end = Date(timeIntervalSinceNow: seconds)
            repeat {
                time += 33_333_333
                session.tick(timestampNanoseconds: time)
                Thread.sleep(forTimeInterval: 0.03)
                queue.sync(execute: microphone.hear)
            } while Date() < end
        }
        queue.sync(execute: capture.start)
        while !queue.sync(execute: { events.contains(.ready) }), time < 1_000_000_000 { run(0) }
        XCTAssertEqual(queue.sync { events }, [.ready])
        for file in files.prefix(2) {
            queue.sync { capture.begin(file.path) }
            run(0.8)
            queue.sync(execute: capture.end)
            let deadline = Date(timeIntervalSinceNow: 60)
            while !queue.sync(execute: { if case .ended? = events.last { true } else { false } }), Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        }
        queue.sync(execute: capture.stop)
        XCTAssertFalse(microphone.isOpen)
        let lengths = events.compactMap { event -> Double? in if case let .ended(seconds) = event { seconds } else { nil } }
        XCTAssertEqual(lengths.count, 2, "\(events)")
        XCTAssertGreaterThan(try XCTUnwrap(lengths.min()), 0.5)
        XCTAssertEqual(events.filter { if case let .thumbnail(image) = $0 { image.width == 300 && image.height == 300 } else { false } }.count, 1)
        func join(_ paths: [URL], _ range: Range<Double>?, _ output: URL) -> Double? {
            let done = expectation(description: output.lastPathComponent)
            var seconds: Double?
            let joining = movies.join(paths.map(\.path), range: range, to: output.path) {
                seconds = $0
                done.fulfill()
            }
            wait(for: [done], timeout: 60)
            joining.cancel()
            return seconds
        }
        XCTAssertEqual(try XCTUnwrap(join(Array(files.prefix(2)), nil, files[2])), lengths.reduce(0, +), accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(join([files[2]], 0.2 ..< 0.7, files[3])), 0.5, accuracy: 0.1)
        for file in files { XCTAssertTrue(try contains("avc1", file) && contains("mp4a", file), file.lastPathComponent) }
        XCTAssertNil(join([folder.appendingPathComponent("missing.mp4")], nil, folder.appendingPathComponent("none.mp4")))
        XCTAssertNil(join(["a\nb", "a\0b"].map(folder.appendingPathComponent), nil, folder.appendingPathComponent("none.mp4")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("none.mp4").path))
    }

    func testAPhotoIsAnUprightJPEG() throws {
        let still = try XCTUnwrap(CameraStill(try frame(width: 64, height: 32, look: .init(matrix: .bt601, isFullRange: true, turn: .quarter))))
        XCTAssertEqual([still.width, still.height], [32, 64])
        XCTAssertEqual(still.rgba.count, 32 * 64 * 4)
        XCTAssertEqual(Array(still.rgba.prefix(4)), [165, 86, 177, 255])
        let photo = try XCTUnwrap(still.jpeg(Platform.headless()))
        XCTAssertEqual(photo.prefix(3), Data([0xFF, 0xD8, 0xFF]))
    }

    func testThePlatformRecordsStories() throws {
        let microphone = Microphone(), platform = WindowsPlatform(FakeOwner(), microphone: microphone)
        let first = try XCTUnwrap(platform.makeStoryCamera()), second = try XCTUnwrap(platform.makeStoryCamera())
        XCTAssertFalse(first.previewLayer === second.previewLayer)
        XCTAssertFalse(first.isRunning)
        let recorder = try XCTUnwrap(platform.cameraVideoRecorder(queue: queue))
        XCTAssertFalse(recorder.hasVideoConnection)
        let round = try XCTUnwrap(platform.videoMessageMovies).capture(videoKilobits: 1000, audioKilobits: 64, on: queue, decoration: { nil }, notify: { _ in })
        XCTAssertFalse(round.preview === first.previewLayer)
        XCTAssertFalse(microphone.isOpen)
    }
}
#endif
