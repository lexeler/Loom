import CLoomHost
import Foundation
import PlatformServices

final class HostVideoEncoder: PlatformVideoEncoder {
    private let export: VideoExport

    init?(_ configuration: PlatformVideoEncoderConfiguration) {
        guard let export = VideoExport(configuration) else { return nil }
        self.export = export
    }

    deinit { export.stop(silently: true) }

    func start(on queue: DispatchQueue, cancelled: @escaping () -> Bool,
               next: @escaping () -> PlatformVideoEncodingFrame, completed: @escaping (Bool) -> Void) {
        export.start(on: queue, cancelled: cancelled, next: next, completed: completed)
    }

    func cancel() { export.stop(silently: false) }
}

private final class VideoExport {
    private let configuration: PlatformVideoEncoderConfiguration
    private let id: UInt32
    private let writer = DispatchQueue(label: "loom.video-writer")
    private let lock = NSLock()
    private var queue: DispatchQueue?
    private var wakesMain = false
    private var stopped = false
    private var silent = false
    private var cancelled: () -> Bool = { false }
    private var next: () -> PlatformVideoEncodingFrame = { .failed }
    private var completed: ((Bool) -> Void)?
    private var timeline = PlatformVideoEncodingTimeline()

    init?(_ configuration: PlatformVideoEncoderConfiguration) {
        let path = configuration.output.path
        guard !path.utf8.contains(0), let bitRate = UInt32(exactly: configuration.bitRate), let interval = UInt32(exactly: configuration.keyFrameInterval) else { return nil }
        self.configuration = configuration
        id = loom_movie_open(path, UInt32(configuration.width), UInt32(configuration.height), bitRate, interval, configuration.codec == .hevc)
        if id == 0 { return nil }
    }

    func start(on queue: DispatchQueue, cancelled: @escaping () -> Bool,
               next: @escaping () -> PlatformVideoEncodingFrame, completed: @escaping (Bool) -> Void) {
        let starts = lock.withLock {
            guard self.queue == nil, !stopped else { return false }
            self.queue = DispatchQueue(label: "loom.video-encoder", target: queue)
            wakesMain = queue.label == DispatchQueue.main.label
            (self.cancelled, self.next, self.completed) = (cancelled, next, completed)
            return true
        }
        if starts { perform(step) }
    }

    func stop(silently: Bool) {
        lock.withLock { (stopped, silent) = (true, silent || silently) }
        loom_movie_close(id)
        writer.async { self.perform { self.resolve(false) } }
    }

    private func perform(_ work: @escaping () -> Void) {
        guard let queue = lock.withLock({ queue }) else { return }
        queue.async(execute: DispatchWorkItem(block: work))
        if wakesMain { HostMainQueue.wake() }
    }

    private func step() {
        guard goesOn else { return resolve(false) }
        let frame = next()
        guard goesOn else { return resolve(false) }
        switch frame {
        case let .image(image, time):
            guard image.width == configuration.width, image.height == configuration.height, timeline.append(time),
                  let pixels = image.pixels(width: image.width, height: image.height, colorSpace: .sRGB) else { return resolve(false) }
            writer.async { [self] in
                let taken = loom_movie_put(id, [UInt8](pixels.premultipliedRGBA), pixels.premultipliedRGBA.count, time.ticks, time.timescale)
                perform { taken ? self.step() : self.resolve(false) }
            }
        case let .finished(time):
            guard timeline.finish(time) else { return resolve(false) }
            writer.async { [self] in
                let written = loom_movie_finish(id, time.ticks, time.timescale)
                perform { self.resolve(written) }
            }
        case .failed: resolve(false)
        }
    }

    private var goesOn: Bool { !lock.withLock { stopped } && !cancelled() }

    private func resolve(_ written: Bool) {
        let success = written && goesOn
        let (answer, silent): (((Bool) -> Void)?, Bool) = lock.withLock {
            defer { (stopped, completed) = (true, nil) }
            return (completed, self.silent)
        }
        (cancelled, next) = ({ true }, { .failed })
        loom_movie_close(id)
        if written, !success { try? FileManager.default.removeItem(at: configuration.output) }
        if !silent { answer?(success) }
    }
}
