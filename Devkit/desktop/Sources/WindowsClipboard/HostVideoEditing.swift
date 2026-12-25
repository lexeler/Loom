#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import PlatformServices

final class HostVideoSource {
    let path: String
    let size: CGSize
    let duration: Int64

    init?(_ url: URL) {
        guard url.isFileURL, let path = Self.path(url) else { return nil }
        let info = loom_video_info(path)
        guard info.duration > 0 else { return nil }
        self.path = path
        size = CGSize(width: Int(info.width), height: Int(info.height))
        duration = info.duration
    }

    static func path(_ url: URL) -> String? {
        let path = url.path.replacingOccurrences(of: "/", with: "\\", options: .literal)
        return path.utf8.contains(0) ? nil : path
    }
}

final class HostVideoComposition {
    private static let slack = 0.5
    private static let sides: ClosedRange<UInt32> = 1 ... 16_384
    let view: LoomVideoView

    init?(_ source: HostVideoSource, size: CGSize, transform: AffineTransform) {
        guard let width = UInt32(exactly: size.width.rounded()), let height = UInt32(exactly: size.height.rounded()),
              Self.sides.contains(width), Self.sides.contains(height),
              let back = transform.inverted(), let turns = Self.turns(transform) else { return nil }
        let corners = [CGPoint.zero, CGPoint(x: size.width, y: size.height)].map(back.transform)
        let frame = CGRect(origin: .zero, size: source.size)
        let part = CGRect(x: min(corners[0].x, corners[1].x), y: min(corners[0].y, corners[1].y),
                          width: abs(corners[1].x - corners[0].x), height: abs(corners[1].y - corners[0].y))
        let shown = part.intersection(frame)
        guard frame.insetBy(dx: -Self.slack, dy: -Self.slack).contains(part), shown.width >= 1, shown.height >= 1 else { return nil }
        view = LoomVideoView(left: Float(shown.minX), top: Float(shown.minY), width: Float(shown.width), height: Float(shown.height),
                             turns: turns.count, mirrored: turns.mirrored, out_width: width, out_height: height)
    }

    func fitted(in limit: CGSize) -> LoomVideoView {
        let zoom = [(limit.width, view.out_width), (limit.height, view.out_height)].filter { $0.0 > 0 }.map { $0.0 / Double($0.1) }.reduce(1, min)
        var view = view
        view.out_width = max(1, UInt32((Double(view.out_width) * zoom).rounded()))
        view.out_height = max(1, UInt32((Double(view.out_height) * zoom).rounded()))
        return view
    }

    private static func turns(_ t: AffineTransform) -> (count: UInt32, mirrored: Bool)? {
        let isMirrored = t.m11 * t.m22 < t.m12 * t.m21, (x, y) = isMirrored ? (-t.m11, -t.m12) : (t.m11, t.m12), slope = 1e-4
        if abs(y) <= abs(x) * slope, abs(t.m21) <= abs(t.m22) * slope { return (x > 0 ? 0 : 2, isMirrored) }
        if abs(x) <= abs(y) * slope, abs(t.m22) <= abs(t.m21) * slope { return (y > 0 ? 1 : 3, isMirrored) }
        return nil
    }
}

final class HostVideoEditSession: PlatformVideoEditSession {
    private static let step = 0.032
    private let source: HostVideoSource
    private var span = (start: 0.0, end: 0.0)
    private var timer: DispatchSourceTimer?
    private var round = 0

    init?(_ url: URL) {
        guard let source = HostVideoSource(url) else { return nil }
        self.source = source
        span.end = duration
    }

    deinit { timer?.cancel() }

    var duration: Double { HostVideoTime.seconds(source.duration) }
    var naturalSize: CGSize { source.size }
    var transform: AffineTransform { AffineTransform.identity }
    var nativeAsset: AnyObject { source }

    func composition(size: CGSize, transform: AffineTransform) -> AnyObject? { HostVideoComposition(source, size: size, transform: transform) }
    func configurePlayback(composition: AnyObject) -> Bool { composition is HostVideoComposition }
    func playbackLayer() -> AnyObject? { nil }

    func seek(time: PlatformVideoTime, end: PlatformVideoTime) {
        stop()
        span = (min(time.seconds, duration), min(end.seconds, duration))
    }

    func play(progress: @escaping (Double) -> Void, ended: @escaping () -> Void) {
        stop()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "loom.video-playback")), began = DispatchTime.now(), (round, start) = (round, span.start)
        timer.setEventHandler { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.round == round else { return }
                self.span.start = min(start + Double(DispatchTime.now().uptimeNanoseconds - began.uptimeNanoseconds) / 1e9, self.span.end)
                progress(self.span.start)
                guard self.round == round, self.span.start >= self.span.end else { return }
                self.stop()
                ended()
            }
            loom_host_signal()
        }
        timer.schedule(deadline: .now() + Self.step, repeating: Self.step)
        self.timer = timer
        timer.resume()
    }

    func stop() {
        round += 1
        timer?.cancel()
        timer = nil
    }

    func thumbnail(composition: AnyObject, time: PlatformVideoTime, maximumSize: CGSize) -> PlatformImage? {
        guard let view = (composition as? HostVideoComposition)?.fitted(in: maximumSize), let ticks = HostVideoTime.ticks(time) else { return nil }
        let (width, height) = (Int(view.out_width), Int(view.out_height))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard loom_video_still_pixels(source.path, ticks, view, &pixels, pixels.count) else { return nil }
        return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(pixels)))
    }
}

final class HostVideoFileExport: PlatformVideoFileExport {
    private enum State {
        case ready
        case running(UInt32)
        case over
    }

    private static let running = HostReplies<Bool>()
    private let lock = NSLock()
    private let source: HostVideoSource
    private let view: LoomVideoView
    private let range: LoomVideoRange
    private let output: String
    private var state = State.ready
    private var length: Double?

    init?(_ request: PlatformVideoFileExportRequest) {
        guard let source = request.asset as? HostVideoSource, let view = (request.composition as? HostVideoComposition)?.view,
              view.out_width.isMultiple(of: 2), view.out_height.isMultiple(of: 2), let output = HostVideoSource.path(request.output),
              let start = HostVideoTime.ticks(request.startTime), let end = HostVideoTime.ticks(request.endTime), start < source.duration else { return nil }
        self.source = source
        self.view = view
        self.output = output
        range = LoomVideoRange(start: start, end: min(end, source.duration), max_bytes: request.maximumBytes)
    }

    var duration: Double? { lock.withLock { length } }

    var progress: Double {
        lock.withLock {
            guard case let .running(id) = state else { return length == nil ? 0 : 1 }
            return loom_video_cut_progress(id)
        }
    }

    func start(completed: @escaping (Bool) -> Void) {
        let started = lock.withLock { () -> Bool in
            guard case .ready = state else { return false }
            let id = Self.running.add { [self] done in
                let info = done ? loom_video_info(output) : LoomVideoInfo()
                lock.withLock {
                    state = .over
                    length = info.duration > 0 ? HostVideoTime.seconds(info.duration) : nil
                }
                completed(info.duration > 0)
            }
            state = .running(id)
            guard loom_video_cut(id, source.path, output, view, range, { HostVideoFileExport.running.answer($0, $1) }) else {
                Self.running.remove(id)
                state = .over
                return false
            }
            return true
        }
        if !started { completed(false) }
    }

    func cancel() {
        lock.withLock {
            if case let .running(id) = state { loom_video_cut_stop(id) } else { state = .over }
        }
    }
}
#endif
