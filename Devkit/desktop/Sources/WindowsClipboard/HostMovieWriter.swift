#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import PlatformServices

private extension LoomMovieFormat {
    init?(width: Int, height: Int, look: PlatformVideoFrame.Look, soundRate: Int = 0, kilobits: Int = 0) {
        guard let width = UInt32(exactly: width), let height = UInt32(exactly: height), let soundRate = UInt32(exactly: soundRate),
              let bitRate = UInt32(exactly: kilobits * 1000) else { return nil }
        self.init(width: width, height: height, turn: look.turn.rawValue, sound_rate: soundRate, bit_rate: bitRate, bt601: look.matrix == .bt601, full_range: look.isFullRange)
    }
}

final class HostMovieWriter: PlatformMovieWriter {
    private final class Ending {
        private let lock = NSLock()
        private var result: Bool?
        private var completed: ((Bool) -> Void)?

        func reach(_ done: Bool) {
            lock.withLock { () -> ((Bool) -> Void)? in
                defer { (result, completed) = (done, nil) }
                return completed
            }?(done)
        }

        func wait(_ completed: @escaping (Bool) -> Void) {
            let result: Bool? = lock.withLock {
                if self.result == nil { self.completed = completed }
                return self.result
            }
            result.map(completed)
        }
    }

    private static let running = HostReplies<Bool>()
    private let ending: Ending
    private let id: UInt32

    init?(_ url: URL, _ format: PlatformMovieFormat) {
        let path = url.path.replacingOccurrences(of: "/", with: "\\", options: .literal), ending = Ending()
        guard url.isFileURL, !path.utf8.contains(0),
              let host = LoomMovieFormat(width: format.width, height: format.height, look: format.look, soundRate: format.soundRate ?? 0, kilobits: format.videoKilobits ?? 0) else { return nil }
        id = Self.running.add(ending.reach)
        self.ending = ending
        guard loom_movie_start(id, path, host, { HostMovieWriter.running.answer($0, $1) }) else {
            Self.running.remove(id)
            return nil
        }
    }

    deinit { cancel() }

    func append(_ frame: PlatformVideoFrame, at time: PlatformVideoTime) -> PlatformMovieAnswer {
        guard let ticks = HostVideoTime.ticks(time) else { return .failed }
        return Self.answer(loom_movie_add_frame(id, frame.planes, frame.planes.count, ticks))
    }

    func append(sound: [UInt8]) -> PlatformMovieAnswer { Self.answer(loom_movie_add_sound(id, sound, sound.count)) }

    func finish(at end: PlatformVideoTime, completed: @escaping (Bool) -> Void) {
        ending.wait { [self] done in withExtendedLifetime(self) { completed(done) } }
        if let ticks = HostVideoTime.ticks(end) { loom_movie_finish(id, ticks) } else { cancel() }
    }

    func cancel() { loom_movie_cancel(id) }

    private static func answer(_ value: UInt32) -> PlatformMovieAnswer {
        switch value {
        case 0: return .written
        case 1: return .skipped
        default: return .failed
        }
    }
}

public struct CameraStill {
    public let width: Int
    public let height: Int
    public let rgba: [UInt8]

    public init?(_ frame: PlatformVideoFrame) {
        guard let format = LoomMovieFormat(width: frame.width, height: frame.height, look: frame.look) else { return nil }
        var pixels = [UInt8](repeating: 0, count: frame.width * frame.height * 4)
        guard loom_movie_still(frame.planes, frame.planes.count, format, &pixels, pixels.count) else { return nil }
        (width, height, rgba) = (Int(frame.displaySize.width), Int(frame.displaySize.height), pixels)
    }

    func jpeg(_ platform: PlatformServicing) -> Data? {
        PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(rgba)))
            .flatMap { platform.jpegData($0.storage, quality: 0.9) }
    }
}

final class HiddenPreview: PlatformVideoSurface {
    func show(_ frame: PlatformVideoFrame) {}
    func clear() {}
}
#endif
