import Foundation
import Glibc
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class FilmTests: XCTestCase {
    private final class Camera: LinuxCameraHost {
        private let lock = NSLock()
        private var receive: ((PlatformCameraEvent) -> Void)?
        private var openings = 0
        private var time: Int64 = 0
        var isOpen: Bool { lock.withLock { receive != nil } }
        var openCount: Int { lock.withLock { openings } }

        func openPipeWireCamera(uniqueID: String, videoNode: UInt32?, receive: @escaping (PlatformCameraEvent) -> Void) -> LinuxCameraConnection { .useV4L2 }

        func openV4L2Camera(node: UInt32, receive: @escaping (PlatformCameraEvent) -> Void) -> PlatformObservation? {
            lock.withLock { (self.receive, openings) = (receive, openings + 1) }
            return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.receive = nil } }
        }

        func show(_ frame: PlatformVideoFrame) {
            time += 33_333_333
            lock.withLock { receive }?(.frame(frame, timestampNanoseconds: time))
        }

        func unplug() { lock.withLock { receive }?(.failed(.deviceRemoved)) }
    }

    private final class Microphone: LinuxMicrophoneBus {
        private let lock = NSLock()
        private var handler: ((PlatformMicrophoneEvent) -> Void)?
        private var openings = 0
        var isOpen: Bool { lock.withLock { handler != nil } }
        var openCount: Int { lock.withLock { openings } }

        func record(device: UInt32?, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation {
            lock.withLock { (self.handler, openings) = (handler, openings + 1) }
            return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.handler = nil } }
        }

        func hear() { lock.withLock { handler }?(.sound([UInt8](repeating: 10, count: 3200))) }
    }

    private let queue = DispatchQueue(label: "film-tests")
    private let camera = Camera(), microphone = Microphone(), program = FilmProgram()
    private var folder = URL(fileURLWithPath: "/")
    private var before: PlatformServicing?

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-films-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        before = Platform.current
        Platform.install(program)
        LinuxPlatform.filmEncoders = program.encoders
    }

    override func tearDownWithError() throws {
        before.map(Platform.install)
        LinuxPlatform.filmEncoders = nil
        try FileManager.default.removeItem(at: folder)
    }

    private func platform(hasCamera: Bool = true) throws -> LinuxPlatform {
        let root = folder.appendingPathComponent("root"), node = root.appendingPathComponent("sys/class/video4linux/video0")
        if hasCamera {
            try FileManager.default.createDirectory(at: node, withIntermediateDirectories: true)
            try Data("Camera\n".utf8).write(to: node.appendingPathComponent("name"))
            try Data("0\n".utf8).write(to: node.appendingPathComponent("index"))
        }
        let idle = LinuxIdleTime(isWaylandSession: false, mutter: { nil }, screenSaver: { nil })
        return LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle, devices: LinuxCaptureDevices(root: root, microphone: microphone), camera: camera)
    }

    private func frame(_ level: UInt8, width: Int = 64, height: Int = 48, turn: PlatformVideoFrame.Turn = .none) throws -> PlatformVideoFrame {
        let count = PlatformVideoFrame.bytes(width: width, height: height)
        let planes = [UInt8](repeating: level, count: width * height) + [UInt8](repeating: 128, count: count - width * height)
        return try XCTUnwrap(PlatformVideoFrame(width: width, height: height, look: .init(turn: turn), planes: planes))
    }

    private func roll(_ count: Int, _ frame: PlatformVideoFrame) {
        for _ in 0 ..< count {
            camera.show(frame)
            microphone.hear()
            Thread.sleep(forTimeInterval: 0.02)
            queue.sync {}
        }
    }

    private func until(_ condition: () -> Bool) -> Bool {
        for _ in 0 ..< 2000 where !queue.sync(execute: condition) { Thread.sleep(forTimeInterval: 0.01) }
        return queue.sync(execute: condition)
    }

    private final class Story {
        let camera: PlatformStoryCamera
        let recorder: PlatformCameraVideoRecorder
        var films: [(url: URL?, seconds: Double)] = []
        var errors = 0

        init(_ camera: PlatformStoryCamera, _ recorder: PlatformCameraVideoRecorder) {
            (self.camera, self.recorder) = (camera, recorder)
            recorder.onFinished = { [unowned self] in films.append(($0, $1)) }
            camera.onRuntimeError = { [unowned self] in errors += 1 }
        }

        func start() -> Bool {
            camera.configure(preferredDeviceID: nil, allowsAudio: true, recordsVideoNote: true) { recorder.install(in: camera.captureSession, allowsAudio: true) }
            return camera.startRunning()
        }
    }

    private func story(_ platform: LinuxPlatform) throws -> Story {
        Story(try XCTUnwrap(platform.makeStoryCamera()), try XCTUnwrap(platform.cameraVideoRecorder(queue: queue)))
    }

    private func patiently(_ write: () -> PlatformMovieAnswer) -> PlatformMovieAnswer {
        var answer = write()
        while answer == .skipped {
            Thread.sleep(forTimeInterval: 0.002)
            answer = write()
        }
        return answer
    }

    private func film(_ name: String, levels: Range<Int>, loudAt: Int, turn: PlatformVideoFrame.Turn = .none) throws -> URL {
        let url = folder.appendingPathComponent(name), first = try frame(UInt8(levels.lowerBound), turn: turn)
        let writer = try XCTUnwrap(PortableMovieWriter(url, PlatformMovieFormat(first, soundRate: 48_000), program.encoders))
        for (index, level) in levels.enumerated() {
            let picture = try frame(UInt8(level), turn: turn), time = try XCTUnwrap(PlatformVideoTime(ticks: Int64(index), timescale: 30))
            XCTAssertEqual(patiently { writer.append(picture, at: time) }, .written)
            let samples = (index * 1600 ..< (index + 1) * 1600).flatMap { sample -> [UInt8] in sample == loudAt ? [0, 64] : [0, 0] }
            XCTAssertEqual(patiently { writer.append(sound: samples) }, .written)
        }
        let done = expectation(description: name)
        writer.finish(at: try XCTUnwrap(PlatformVideoTime(ticks: Int64(levels.count), timescale: 30))) {
            XCTAssertTrue($0)
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        return url
    }

    private func join(_ parts: [URL], _ range: Range<Double>? = nil, to name: String) throws -> (seconds: Double?, film: Film?) {
        let movies = try XCTUnwrap(platform().videoMessageMovies), done = expectation(description: name), output = folder.appendingPathComponent(name)
        var seconds: Double?
        let joining = movies.join(parts.map(\.path), range: range, to: output.path) {
            seconds = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        joining.cancel()
        return (seconds, Film(output))
    }

    private func levels(_ film: Film?) -> [Int] { film?.pictures.map { Int($0.planes[0]) } ?? [] }
    private func loud(_ film: Film?) -> [Int] { film?.sound.indices.filter { film?.sound[$0] ?? 0 > 8000 } ?? [] }

    func testPictureAndSoundKeepTheirPlaces() throws {
        let film = try XCTUnwrap(Film(film("a.mp4", levels: 20 ..< 50, loudAt: 24_000)))
        XCTAssertEqual(film.trackCount, 2)
        XCTAssertEqual(film.seconds, 1, accuracy: 0.0001)
        XCTAssertEqual(levels(film), Array(20 ..< 50))
        XCTAssertEqual(film.pictures[15].time, 0.5, accuracy: 0.0001)
        XCTAssertEqual(loud(film), [24_000])
        XCTAssertEqual(film.sound.count, 48_000)
    }

    func testATurnedCameraGivesAnUprightFilm() throws {
        let film = try XCTUnwrap(Film(film("turned.mp4", levels: 20 ..< 26, loudAt: 0, turn: .quarter)))
        XCTAssertEqual([film.width, film.height], [48, 64])
    }

    func testPartsAreJoinedInOrder() throws {
        let parts = [try film("a.mp4", levels: 20 ..< 50, loudAt: 24_000), try film("b.mp4", levels: 100 ..< 115, loudAt: 4_800)]
        let (seconds, film) = try join(parts, to: "whole.mp4")
        XCTAssertEqual(try XCTUnwrap(seconds), 1.5, accuracy: 0.002)
        XCTAssertEqual(levels(film), Array(20 ..< 50) + Array(100 ..< 115))
        XCTAssertEqual(try XCTUnwrap(film).pictures[30].time, 1, accuracy: 0.002)
        let loud = loud(film)
        XCTAssertEqual(loud.count, 2)
        XCTAssertEqual(try XCTUnwrap(loud.first), 24_000)
        XCTAssertEqual(try XCTUnwrap(loud.last), 52_800, accuracy: 80)
    }

    func testARangeMayBeginAndEndInAnyPart() throws {
        let parts = [try film("a.mp4", levels: 20 ..< 50, loudAt: 24_000), try film("b.mp4", levels: 100 ..< 115, loudAt: 4_800)]
        let middle = try join(parts, 0.45 ..< 1.2, to: "middle.mp4")
        XCTAssertEqual(try XCTUnwrap(middle.seconds), 0.75, accuracy: 0.002)
        XCTAssertEqual(levels(middle.film), Array(33 ..< 50) + Array(100 ..< 106))
        XCTAssertEqual(loud(middle.film).count, 2)
        XCTAssertEqual(try XCTUnwrap(loud(middle.film).first), 2_400, accuracy: 80)
        XCTAssertEqual(try XCTUnwrap(loud(middle.film).last), 31_200, accuracy: 80)
        let last = try join(parts, 1.2 ..< 1.4, to: "last.mp4")
        XCTAssertEqual(levels(last.film), Array(106 ..< 112))
        XCTAssertEqual(loud(last.film), [])
        let rest = try join(parts, 1.4 ..< 90, to: "rest.mp4")
        XCTAssertEqual(try XCTUnwrap(rest.seconds), 0.1, accuracy: 0.002)
        XCTAssertEqual(levels(rest.film), Array(112 ..< 115))
    }

    func testOneWholePartIsCopied() throws {
        let part = try film("a.mp4", levels: 20 ..< 50, loudAt: 24_000)
        XCTAssertEqual(try XCTUnwrap(join([part], to: "copy.mp4").seconds), 1, accuracy: 0.001)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("copy.mp4")), try Data(contentsOf: part))
    }

    func testAJoinThatFailsLeavesNoFile() throws {
        let part = try film("a.mp4", levels: 20 ..< 50, loudAt: 24_000), missing = folder.appendingPathComponent("missing.mp4"), kept = folder.appendingPathComponent("kept.mp4")
        for (parts, range) in [([missing], nil), ([part, missing], nil), ([missing, part], 0 ..< 0.5), ([part], 5 ..< 6)] as [([URL], Range<Double>?)] {
            XCTAssertNil(try join(parts, range, to: "none.mp4").seconds)
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("none.mp4").path))
        }
        try Data([1]).write(to: kept)
        XCTAssertNil(try join([part], to: "kept.mp4").seconds)
        XCTAssertNil(try join([part, part], to: "kept.mp4").seconds)
        XCTAssertEqual(try Data(contentsOf: kept), Data([1]))
    }

    func testACancelledJoinAnswersOnceWithoutAFile() throws {
        let part = try film("a.mp4", levels: 20 ..< 200, loudAt: 0), movies = try XCTUnwrap(platform().videoMessageMovies), done = expectation(description: "answered")
        done.assertForOverFulfill = true
        let output = folder.appendingPathComponent("cancelled.mp4")
        movies.join([String](repeating: part.path, count: 20), range: nil, to: output.path) {
            XCTAssertNil($0)
            done.fulfill()
        }.cancel()
        wait(for: [done], timeout: 60)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testAJoinCancelledWhileItWritesLeavesNoFile() throws {
        let parts = [String](repeating: try film("a.mp4", levels: 20 ..< 50, loudAt: 0).path, count: 4), output = folder.appendingPathComponent("cancelled.mp4")
        let movies = try XCTUnwrap(platform().videoMessageMovies), done = expectation(description: "answered"), isKnown = DispatchSemaphore(value: 0)
        var joining: PlatformObservation?, pictures = 0
        program.onPicture = {
            pictures += 1
            guard pictures == 60 else { return }
            isKnown.wait()
            XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
            joining?.cancel()
        }
        joining = movies.join(parts, range: nil, to: output.path) {
            XCTAssertNil($0)
            done.fulfill()
        }
        isKnown.signal()
        wait(for: [done], timeout: 60)
        XCTAssertLessThan(pictures, 120)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testAStoryIsRecordedAndTheDevicesCloseWithIt() throws {
        let story = try story(platform())
        XCTAssertEqual([camera.openCount, microphone.openCount], [0, 0])
        XCTAssertTrue(queue.sync(execute: story.start))
        XCTAssertTrue(camera.isOpen && microphone.isOpen)
        roll(5, try frame(90))
        queue.sync { story.recorder.record(maximumDuration: 60) }
        roll(25, try frame(90))
        queue.sync(execute: story.recorder.stop)
        XCTAssertTrue(until { !story.films.isEmpty })
        queue.sync(execute: story.camera.stopRunning)
        XCTAssertFalse(camera.isOpen || microphone.isOpen)
        let (url, seconds) = try XCTUnwrap(story.films.first), written = try XCTUnwrap(url)
        defer { try? FileManager.default.removeItem(at: written) }
        let film = try XCTUnwrap(Film(written))
        XCTAssertEqual(film.trackCount, 2)
        XCTAssertGreaterThan(seconds, 0.2)
        XCTAssertEqual(film.seconds, seconds, accuracy: 0.001)
        XCTAssertEqual(Double(film.sound.count) / 48_000, seconds, accuracy: 0.03)
        roll(3, try frame(90))
        XCTAssertEqual([camera.openCount, microphone.openCount], [1, 1])
    }

    func testAMicrophoneThatMayNotBeUsedStaysClosed() throws {
        program.capturePermissions = HeadlessCapturePermissions(statuses: [.video: .granted, .audio: .denied])
        let story = try story(platform())
        XCTAssertTrue(queue.sync(execute: story.start))
        queue.sync { story.recorder.record(maximumDuration: 60) }
        roll(15, try frame(90))
        queue.sync(execute: story.recorder.stop)
        XCTAssertTrue(until { !story.films.isEmpty })
        queue.sync(execute: story.camera.stopRunning)
        let url = try XCTUnwrap(story.films.first?.url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(Film(url)?.trackCount, 1)
        XCTAssertEqual(microphone.openCount, 0)
    }

    func testAnUnpluggedCameraKeepsTheFilmSoFar() throws {
        let story = try story(platform())
        XCTAssertTrue(queue.sync(execute: story.start))
        queue.sync { story.recorder.record(maximumDuration: 60) }
        roll(15, try frame(90))
        camera.unplug()
        XCTAssertTrue(until { !story.films.isEmpty })
        XCTAssertEqual(story.errors, 1)
        XCTAssertFalse(story.camera.isRunning || camera.isOpen || microphone.isOpen)
        let url = try XCTUnwrap(story.films.first?.url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertGreaterThan(try XCTUnwrap(Film(url)).pictures.count, 1)
    }

    func testAFullDiskEndsTheRecordingWithoutAFile() throws {
        let story = try story(platform()), folder = FileManager.default.temporaryDirectory
        func films() throws -> Set<String> { Set(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".mp4") }) }
        let earlier = try films()
        XCTAssertTrue(queue.sync(execute: story.start))
        var usual = rlimit()
        XCTAssertEqual(getrlimit(__rlimit_resource_t(1), &usual), 0)
        var small = rlimit(rlim_cur: 60_000, rlim_max: usual.rlim_max)
        let handler = signal(SIGXFSZ, SIG_IGN)
        XCTAssertEqual(setrlimit(__rlimit_resource_t(1), &small), 0)
        queue.sync { story.recorder.record(maximumDuration: 60) }
        let frame = try frame(90)
        for _ in 0 ..< 200 where queue.sync(execute: { story.films.isEmpty }) { roll(1, frame) }
        setrlimit(__rlimit_resource_t(1), &usual)
        signal(SIGXFSZ, handler)
        queue.sync(execute: story.camera.stopRunning)
        XCTAssertEqual(story.films.count, 1)
        XCTAssertNil(story.films.first?.url)
        XCTAssertEqual(try films().subtracting(earlier), [])
    }

    func testAMessageGoesOnAfterAPause() throws {
        let movies = try XCTUnwrap(platform().videoMessageMovies), parts = ["first.mp4", "second.mp4"].map(folder.appendingPathComponent)
        var events: [PlatformVideoMessageEvent] = []
        let capture = movies.capture(videoKilobits: 1000, audioKilobits: 64, on: queue, decoration: { nil }, notify: { events.append($0) })
        XCTAssertEqual([camera.openCount, microphone.openCount], [0, 0])
        queue.sync(execute: capture.start)
        let picture = try frame(90, width: 640, height: 480)
        for _ in 0 ..< 100 where queue.sync(execute: { !events.contains(.ready) }) { roll(1, picture) }
        var lengths: [Double] { events.compactMap { if case let .ended(seconds) = $0 { seconds } else { nil } } }
        for (index, part) in parts.enumerated() {
            queue.sync { capture.begin(part.path) }
            roll(12, picture)
            queue.sync(execute: capture.end)
            XCTAssertTrue(until { lengths.count == index + 1 })
            roll(3, picture)
        }
        queue.sync(execute: capture.stop)
        XCTAssertFalse(camera.isOpen || microphone.isOpen)
        let films = parts.compactMap(Film.init), whole = try join(parts, to: "whole.mp4")
        XCTAssertEqual(films.map { [$0.width, $0.height, $0.trackCount] }, [[300, 300, 2], [300, 300, 2]])
        for (film, seconds) in zip(films, lengths) { XCTAssertEqual(film.seconds, seconds, accuracy: 0.001) }
        XCTAssertEqual(try XCTUnwrap(whole.seconds), lengths.reduce(0, +), accuracy: 0.005)
        XCTAssertEqual(whole.film?.pictures.count, films.reduce(0) { $0 + $1.pictures.count })
    }

    func testAMessageSaysThatTheCameraIsGone() throws {
        var events: [PlatformVideoMessageEvent] = []
        let capture = try XCTUnwrap(platform().videoMessageMovies).capture(videoKilobits: 1000, audioKilobits: 64, on: queue, decoration: { nil }, notify: { events.append($0) })
        queue.sync(execute: capture.start)
        camera.unplug()
        XCTAssertTrue(until { events == [.failed(.deviceRemoved)] })
        queue.sync(execute: capture.stop)
        XCTAssertFalse(camera.isOpen || microphone.isOpen)
    }

    func testWithoutACameraNothingOpens() throws {
        let platform = try platform(hasCamera: false), story = try story(platform)
        XCTAssertFalse(queue.sync(execute: story.start))
        var events: [PlatformVideoMessageEvent] = []
        let capture = try XCTUnwrap(platform.videoMessageMovies).capture(videoKilobits: 1000, audioKilobits: 64, on: queue, decoration: { nil }, notify: { events.append($0) })
        queue.sync(execute: capture.start)
        XCTAssertTrue(until { events == [.failed(.unavailable)] })
        XCTAssertEqual([camera.openCount, microphone.openCount], [0, 0])
    }

    func testWithoutEncodersTheCameraOpensForPhotos() throws {
        LinuxPlatform.filmEncoders = nil
        let platform = try platform(), story = try XCTUnwrap(platform.makeStoryCamera())
        XCTAssertNil(platform.cameraVideoRecorder(queue: queue))
        XCTAssertNil(platform.videoMessageMovies)
        story.configure(preferredDeviceID: nil, allowsAudio: true, recordsVideoNote: false) {}
        XCTAssertTrue(story.hasVideoInput && story.startRunning() && story.hasActivePhotoConnection)
        let taken = expectation(description: "photo")
        story.capturePhoto {
            XCTAssertEqual($0?.prefix(3), Data([0xFF, 0xD8, 0xFF]))
            taken.fulfill()
        }
        roll(1, try frame(90))
        wait(for: [taken], timeout: 60)
        story.stopRunning()
        XCTAssertFalse(camera.isOpen)
        XCTAssertEqual(microphone.openCount, 0)
    }

    func testARecorderIsConnectedAsSoonAsItIsInstalled() throws {
        let story = try story(platform())
        XCTAssertFalse(story.recorder.hasVideoConnection)
        queue.sync {
            story.camera.configure(preferredDeviceID: nil, allowsAudio: true, recordsVideoNote: false) {
                story.recorder.install(in: story.camera.captureSession, allowsAudio: true)
                XCTAssertTrue(story.recorder.hasVideoConnection)
            }
        }
        XCTAssertEqual([camera.openCount, microphone.openCount], [0, 0])
    }

    func testPartsNeedFilmEditing() throws {
        program.edits = false
        XCTAssertNotNil(try platform().cameraVideoRecorder(queue: queue))
        XCTAssertNil(try platform().videoMessageMovies)
    }

    func testASecondWindowRecordsToo() throws {
        Platform.install(try platform())
        XCTAssertNotNil(try platform().cameraVideoRecorder(queue: queue))
        XCTAssertNotNil(try platform().videoMessageMovies)
    }
}
