#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import PlatformServices

final class HostVideoEncoder: PlatformVideoEncoder {
    private let configuration: PlatformVideoEncoderConfiguration
    private let lock = NSLock()
    private var used = false
    private var export: VideoExport?

    init?(_ configuration: PlatformVideoEncoderConfiguration) {
        guard configuration.width.isMultiple(of: 2), configuration.height.isMultiple(of: 2),
              UInt32(exactly: configuration.bitRate) != nil, UInt32(exactly: configuration.keyFrameInterval) != nil else { return nil }
        self.configuration = configuration
    }

    deinit { export?.stop(silently: true) }

    func start(on queue: DispatchQueue, cancelled: @escaping () -> Bool,
               next: @escaping () -> PlatformVideoEncodingFrame, completed: @escaping (Bool) -> Void) {
        let started = lock.withLock { () -> VideoExport? in
            guard !used else { return nil }
            used = true
            export = VideoExport(configuration, queue: queue, cancelled: cancelled, next: next, completed: completed)
            return export
        }
        started?.begin()
    }

    func cancel() {
        lock.withLock { () -> VideoExport? in
            used = true
            return export
        }?.stop(silently: false)
    }
}

private final class VideoExport {
    private enum Event {
        case wanted
        case finished(Bool)
    }

    private struct Picture {
        let image: PlatformImage
        let time: PlatformVideoTime
    }

    private static let running = HostReplies<Event>()
    private static let second: Int64 = 10_000_000

    private let configuration: PlatformVideoEncoderConfiguration
    private let queue: DispatchQueue
    private let wakesMain: Bool
    private let cancelled: () -> Bool
    private let next: () -> PlatformVideoEncodingFrame
    private var completed: ((Bool) -> Void)?
    private var timeline = PlatformVideoEncodingTimeline()
    private var current: Picture?
    private var following: Picture?
    private var id: UInt32?
    private var stopped = false

    init(_ configuration: PlatformVideoEncoderConfiguration, queue: DispatchQueue, cancelled: @escaping () -> Bool,
         next: @escaping () -> PlatformVideoEncodingFrame, completed: @escaping (Bool) -> Void) {
        self.configuration = configuration
        self.queue = DispatchQueue(label: "loom.video-encoder", target: queue)
        wakesMain = queue.label == DispatchQueue.main.label
        self.cancelled = cancelled
        self.next = next
        self.completed = completed
    }

    func begin() { perform(open) }

    func stop(silently: Bool) {
        perform { [self] in
            if silently { completed = nil }
            stop()
        }
    }

    private func perform(_ work: @escaping () -> Void) {
        queue.async(execute: DispatchWorkItem(block: work))
        if wakesMain { loom_host_signal() }
    }

    private func open() {
        guard !stopped, advance(), advance(), let format else { return resolve(false) }
        let id = Self.running.add { [self] event in perform { self.handle(event) } }
        let path = configuration.output.path.replacingOccurrences(of: "/", with: "\\", options: .literal)
        guard !path.utf8.contains(0), loom_video_start(id, path, format, { VideoExport.running.send($0, .wanted) }, { VideoExport.running.answer($0, .finished($1)) }) else {
            Self.running.remove(id)
            return resolve(false)
        }
        self.id = id
    }

    private func handle(_ event: Event) {
        switch event {
        case .wanted:
            guard !stopped, let id else { return }
            guard !cancelled() else { return stop() }
            guard let current else { return loom_video_end(id) }
            guard let end = following?.time ?? timeline.endTime, let time = Self.ticks(current.time), let limit = Self.ticks(end), limit > time,
                  let pixels = current.image.pixels(width: configuration.width, height: configuration.height, colorSpace: .sRGB) else { return stop() }
            loom_video_pixels(id, [UInt8](pixels.premultipliedRGBA), pixels.premultipliedRGBA.count, time, limit - time)
            if !advance() { stop() }
        case let .finished(done):
            let success = done && !stopped && !cancelled()
            if done, !success { try? FileManager.default.removeItem(at: configuration.output) }
            resolve(success)
        }
    }

    private func advance() -> Bool {
        current = following
        following = nil
        guard timeline.endTime == nil else { return true }
        guard !cancelled() else { return false }
        let frame = next()
        guard !cancelled() else { return false }
        switch frame {
        case let .image(image, time):
            guard image.width == configuration.width, image.height == configuration.height, timeline.append(time) else { return false }
            following = Picture(image: image, time: time)
            return true
        case let .finished(time): return timeline.finish(time)
        case .failed: return false
        }
    }

    private var format: LoomVideoFormat? {
        guard let start = current?.time, let next = following?.time ?? timeline.endTime, let from = Self.ticks(start), let to = Self.ticks(next), to > from else { return nil }
        let step = start.timescale == next.timescale ? (rate: Int64(next.timescale), base: next.ticks - start.ticks) : (rate: Self.second, base: to - from)
        let divisor = Self.divisor(step.rate, step.base)
        guard let rate = UInt32(exactly: step.rate / divisor), let base = UInt32(exactly: step.base / divisor) else { return nil }
        return LoomVideoFormat(width: UInt32(configuration.width), height: UInt32(configuration.height), rate: rate, rate_base: base,
                               bit_rate: UInt32(configuration.bitRate), key_interval: UInt32(configuration.keyFrameInterval), hevc: configuration.codec == .hevc)
    }

    private static func ticks(_ time: PlatformVideoTime) -> Int64? {
        let scale = Int64(time.timescale)
        let whole = (time.ticks / scale).multipliedReportingOverflow(by: second)
        let sum = whole.partialValue.addingReportingOverflow(time.ticks % scale * second / scale)
        return whole.overflow || sum.overflow ? nil : sum.partialValue
    }

    private static func divisor(_ a: Int64, _ b: Int64) -> Int64 { b == 0 ? a : divisor(b, a % b) }

    private func stop() {
        guard !stopped else { return }
        stopped = true
        current = nil
        following = nil
        if let id { loom_video_cancel(id) } else { resolve(false) }
    }

    private func resolve(_ success: Bool) {
        stopped = true
        completed?(success)
        completed = nil
    }
}
#endif
