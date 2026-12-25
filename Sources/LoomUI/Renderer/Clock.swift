import Foundation
import LoomCore
import LoomCoreAnimation

public final class Clock {
    private final class Entry {
        let due: Double
        let order: Int
        var work: (() -> Void)?

        init(_ due: Double, _ order: Int, _ work: @escaping () -> Void) {
            self.due = due
            self.order = order
            self.work = work
        }
    }

    private static let longestFrame = 0.1

    public var uptime: () -> Double = { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
    public private(set) var advanced = 0.0
    private var advancedAt: Double?
    private var origin: Double?
    var mediaOffset: Double { origin ?? started }
    var media: Double { mediaOffset + now }
    public var now: Double { advanced + (advancedAt.map { uptime() - $0 } ?? 0) }
    private var started: Double { max(1, uptime() - advanced) }
    private var entries: [Entry] = []
    private var order = 0
    let frames = LoomFrameClockRegistry()

    public init() {}

    var next: Double? {
        entries.removeAll { $0.work == nil }
        return [entries.map(\.due).min(), frames.nextTick(after: advanced)].compactMap { $0 }.min()
    }

    @discardableResult
    public func schedule(_ delay: Double, _ work: @escaping () -> Void) -> () -> Void {
        order += 1
        let entry = Entry(now + max(0, delay), order, work)
        entries.append(entry)
        return { [weak entry] in entry?.work = nil }
    }

    func advance(to time: Double, resumingFrames: Bool = false, with root: Clock? = nil) {
        let time = max(advanced, time)
        if resumingFrames { frames.pause(for: time - advanced) }
        advanced = time
        advancedAt = uptime()
        if let root, root !== self { origin = root.mediaOffset } else if origin == nil { origin = started }
        let due = entries.filter { $0.due <= advanced }.sorted { ($0.due, $0.order) < ($1.due, $1.order) }
        entries.removeAll { $0.due <= advanced }
        frames.deliver(at: advanced, ordered: true)
        for entry in due { entry.work?() }
    }

    public func install(in libraries: LoomLibraries, for document: Document) -> LoomLibraries {
        guard document.functions.contains("time.media") else { return libraries }
        let result = LoomLibraries().merged(with: libraries)
        result.implement("time.media") { [weak self] _ in self.map { .double($0.media) } ?? .null }
        return result
    }

    func timer(_ kind: LoomTimerKind, _ seconds: Double, _ fire: @escaping () -> Void) -> () -> Void {
        guard kind == .every else { return schedule(seconds, fire) }
        let interval = max(0.01, seconds)
        var due = now + interval
        var cancel: () -> Void = {}
        var stopped = false
        func arm() {
            cancel = schedule(due - now) { [self] in
                let late = now - due, passed = Int(late / interval) + 1
                due += Double(passed) * interval
                arm()
                for _ in 0..<(late > Self.longestFrame ? 1 : passed) where !stopped { fire() }
            }
        }
        arm()
        return {
            stopped = true
            cancel()
        }
    }
}
