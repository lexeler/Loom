import Foundation
import LoomCore
import LoomCoreAnimation

public final class LoomFrameLink {
    fileprivate weak var frames: LoomScreenFrames?
    fileprivate let interval: Double
    fileprivate let tick: (Double) -> Void
    fileprivate var last: Double = 0
    fileprivate var isValid = true

    public var isPaused: Bool {
        didSet {
            guard isPaused != oldValue else { return }
            last = 0
            frames?.refresh()
        }
    }

    fileprivate init(frames: LoomScreenFrames, maxFps: Double, paused: Bool, tick: @escaping (Double) -> Void) {
        self.frames = frames
        self.interval = maxFps.isFinite && maxFps > 0 ? 1 / maxFps : 0
        self.isPaused = paused
        self.tick = tick
    }

    fileprivate var isActive: Bool { isValid && !isPaused }

    public func invalidate() {
        guard isValid else { return }
        isValid = false
        frames?.refresh()
    }
}

public final class LoomScreenFrames {
    public static let shared = LoomScreenFrames()

    public init() {}

    private final class Entry {
        weak var link: LoomFrameLink?
        init(_ link: LoomFrameLink) { self.link = link }
    }

    private var entries: [Entry] = []
    private var link: LoomDisplayLink?
    private weak var linkScreen: LoomFrameScreen?
    private var timer: DispatchSourceTimer?
    private var timerRate: Double = 0
    private var stopObserving: (() -> Void)?
    private var delivering = false
    private var needsRefresh = false
    public private(set) var deliveredFrames = 0
    public private(set) var frameTime: Double = 0
    private(set) var frameGrid: MetalGlassSegmentedLens.FrameGrid?
    public var vsyncPeriod: Double { frameGrid?.period ?? 0 }
    var givesPassedTime = LoomPlatformScreens.givesPassedTime
    var hostTime: () -> Double = { LoomHostClock.now }

    var modelTime: Double {
        let host = hostTime()
        return frameTime > 0 && abs(host - frameTime) < 0.25 ? frameTime : host
    }

    public var isForeground = true {
        didSet { if isForeground != oldValue { refresh() } }
    }

    public var isRunning: Bool { link != nil || timer != nil }

    public func link(maxFps: Double = 60, paused: Bool = false, _ tick: @escaping (Double) -> Void) -> LoomFrameLink {
        let link = LoomFrameLink(frames: self, maxFps: maxFps, paused: paused, tick: tick)
        entries.append(Entry(link))
        refresh()
        return link
    }

    private var active: [LoomFrameLink] {
        entries.compactMap { $0.link }.filter { $0.isActive }
    }

    private var screenRate: Double {
        Double(LoomPlatformScreens.current.map { LoomFrameClock.benchRate ?? $0.frameRate } ?? 60)
    }

    static func ticks(every interval: Double, at rate: Double) -> Double {
        rate / max(1, (rate * interval * 0.9 - 1e-9).rounded(.up))
    }

    static func rate(for intervals: [Double], screenRate top: Double) -> Double {
        guard top.isFinite, top > 0 else { return 60 }
        guard !intervals.isEmpty, intervals.allSatisfy({ $0.isFinite && $0 > 0 }) else { return top }
        let wanted = intervals.map { ticks(every: $0, at: top) }
        let fastest = wanted.max() ?? top
        guard fastest.isFinite, fastest > 0 else { return top }
        let rawDivisor = (top / fastest).rounded(.up)
        let maxDivisor = rawDivisor.isFinite ? Int(max(1, min(4096, rawDivisor))) : 4096
        for divisor in stride(from: maxDivisor, to: 1, by: -1) {
            let rate = top / Double(divisor)
            if zip(intervals, wanted).allSatisfy({ ticks(every: $0, at: rate) >= $1 - 1e-9 }) { return rate }
        }
        return top
    }

    func refresh() {
        if delivering {
            needsRefresh = true
            return
        }
        entries.removeAll { $0.link?.isValid != true }
        let active = self.active
        guard isForeground, !active.isEmpty else {
            stop()
            return
        }
        start(rate: LoomScreenFrames.rate(for: active.map { $0.interval }, screenRate: screenRate))
    }

    private func start(rate: Double) {
        observe()
        let screen = LoomPlatformScreens.current
        if link == nil || linkScreen !== screen {
            link?.invalidate()
            link = screen?.makeDisplayLink { [weak self] in self?.deliver(timestamp: $0.timestamp, target: $0.target, refresh: $0.duration) }
            linkScreen = screen
        }
        if let link {
            timer?.cancel()
            timer = nil
            link.setRate(rate >= screenRate ? nil : .steady(Float(rate)))
            return
        }
        if timer == nil {
            let created = DispatchSource.makeTimerSource(queue: .main)
            created.setEventHandler { [weak self] in self?.timerStep() }
            created.resume()
            timer = created
            timerRate = 0
        }
        if rate != timerRate, let timer {
            timerRate = rate
            timer.schedule(deadline: .now() + 1 / rate, repeating: 1 / rate, leeway: .milliseconds(2))
        }
    }

    private func stop() {
        link?.invalidate()
        link = nil
        linkScreen = nil
        timer?.cancel()
        timer = nil
        timerRate = 0
        stopObserving?()
        stopObserving = nil
    }

    private func observe() {
        guard stopObserving == nil else { return }
        stopObserving = LoomPlatformScreens.observe { [weak self] in self?.refresh() }
    }

    func deliver(timestamp: Double, target: Double, refresh: Double) {
        let interval = target - timestamp
        let period = refresh > 0 ? refresh : interval
        if period > 0 {
            var grid = frameGrid ?? MetalGlassSegmentedLens.FrameGrid(origin: target, period: period)
            frameGrid = nil
            grid.noteFrame(target: target, timestamp: timestamp, period: period)
            frameGrid = grid
        }
        deliver(now: target, period: min(max(interval, 1.0 / 480), 0.1))
    }

    func timerStep() {
        frameGrid = nil
        deliver(now: hostTime(), period: timerRate > 0 ? 1 / timerRate : 1.0 / 60)
    }

    func deliver(now time: Double, period: Double) {
        let now = givesPassedTime ? max(time, frameTime) : time
        deliveredFrames += 1
        frameTime = now
        delivering = true
        let due = active.filter { link in
            guard link.last > 0 else { return true }
            return (link.interval <= 0 || now - link.last >= link.interval * 0.9) && (!givesPassedTime || now > link.last)
        }
        let batched = due.count > 1
        if batched { LoomLayerTransaction.begin() }
        for link in due where link.isActive {
            let passed = link.last > 0 ? min(now - link.last, link.interval + 0.1) : link.interval > 0 ? link.interval : vsyncPeriod > 0 ? vsyncPeriod : period
            link.last = now
            link.tick(givesPassedTime ? passed : link.interval > 0 ? link.interval : period)
        }
        if batched { LoomLayerTransaction.commit() }
        delivering = false
        let lost = entries.contains { $0.link?.isValid != true }
        if needsRefresh || lost {
            needsRefresh = false
            refresh()
        }
    }
}

extension LoomScreenFrames: LoomFrameDriver {
    public func loomFrames(maxFps: Double, _ tick: @escaping (Double) -> Void) -> () -> Void {
        let link = self.link(maxFps: maxFps, tick)
        return { link.invalidate() }
    }
}

public final class LoomTween {
    private var link: LoomFrameLink?
    private let curve: LoomCurve
    private let from: CGFloat
    private let to: CGFloat
    private let start: Double
    private let now: () -> Double
    private let update: (CGFloat) -> Void
    private let completion: () -> Void

    public init(duration: Double, from: CGFloat, to: CGFloat, curve: LoomCurve.Kind = .timing("easeOut"), frames: LoomScreenFrames = .shared, now: @escaping () -> Double = { LoomHostClock.now }, update: @escaping (CGFloat) -> Void, completion: @escaping () -> Void = {}) {
        self.curve = LoomCurve(kind: curve, duration: max(0, duration), delay: 0)
        self.from = from
        self.to = to
        self.now = now
        self.start = now()
        self.update = update
        self.completion = completion
        update(from)
        self.link = frames.link(maxFps: 0) { [weak self] _ in self?.step() }
    }

    deinit {
        link?.invalidate()
    }

    public var isRunning: Bool { link != nil }

    public func invalidate() {
        link?.invalidate()
        link = nil
    }

    private func step() {
        guard link != nil else { return }
        let elapsed = now() - start
        let progress = CGFloat(curve.progress(at: elapsed))
        update(from + (to - from) * progress)
        guard elapsed >= curve.duration else { return }
        invalidate()
        completion()
    }
}
