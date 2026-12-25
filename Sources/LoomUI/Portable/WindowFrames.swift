#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation

public final class LoomWindowFrames: LoomFrameScreen {
    public static var current: () -> LoomWindowFrames? = { nil }
    private static let patience = 0.09
    private static let pull = 0.2
    private static let wakesEarly = 0.004

    private final class Link: LoomDisplayLink {
        let frames: LoomWindowFrames
        let step: (LoomFrameTick) -> Void
        var rate: LoomFrameRatePreference?
        var last = -Double.infinity
        var target: Double
        var isValid = true

        init(_ frames: LoomWindowFrames, target: Double, _ step: @escaping (LoomFrameTick) -> Void) { (self.frames, self.target, self.step) = (frames, target, step) }
        deinit { frames.settle() }

        func setRate(_ rate: LoomFrameRatePreference?) {
            guard rate != self.rate else { return }
            self.rate = rate
            frames.settle()
        }

        func invalidate() {
            isValid = false
            frames.settle()
        }
    }

    private struct Reference { weak var link: Link? }

    private let request: (Double) -> Void
    private let now: () -> Double
    private var references: [Reference] = []
    private var watch: DispatchSourceTimer?
    private var isStepping = false
    private var stepped = 0.0
    private var beat = -Double.infinity
    private var target = -Double.infinity
    private var refresh: Double?
    public private(set) var frameRate = 60

    public init(now: @escaping () -> Double = { LoomHostClock.now }, request: @escaping (Double) -> Void) { (self.now, self.request) = (now, request) }
    deinit { watch?.cancel() }

    private var links: [Link] { references.compactMap(\.link).filter(\.isValid) }
    public var isRunning: Bool { !links.isEmpty }
    private var period: Double { refresh ?? 1 / Double(frameRate) }

    static func spacing(of rate: LoomFrameRatePreference?, at screenRate: Int) -> Int {
        guard let rate, rate.preferred > 0 else { return 1 }
        let ratio = Double(screenRate) / Double(rate.preferred), whole = ratio.rounded()
        if rate.minimum == rate.maximum, whole >= 1, abs(ratio - whole) < 1e-3 { return Int(whole) }
        let least = max(1, Int((ratio * 0.9 - 1e-9).rounded(.up)))
        return least > 1 && Float(screenRate) / Float(least) < rate.minimum * 0.95 ? least - 1 : least
    }

    private func gap(after link: Link) -> Double {
        let spacing = Self.spacing(of: link.rate, at: frameRate)
        guard spacing > 1, let rate = link.rate else { return 0 }
        return refresh.map { (Double(spacing) - 0.5) * $0 } ?? 0.9 / Double(rate.preferred) + 1e-7
    }

    public func makeDisplayLink(_ step: @escaping (LoomFrameTick) -> Void) -> LoomDisplayLink? {
        let link = Link(self, target: max(target, now() + period), step)
        references.append(Reference(link: link))
        settle()
        return link
    }

    public func step(at time: Double, refresh told: Double = 0) {
        refresh = told > 0 && told.isFinite ? told : nil
        let rate = refresh.map { max(1, Int((1 / $0).rounded())) } ?? frameRate
        if rate != frameRate {
            frameRate = rate
            LoomPlatformScreens.changed()
        }
        refresh = refresh.map { max($0, 1 / Double(frameRate)) }
        deliver(time, even: refresh.map { even(time, $0) } ?? time)
    }

    private func even(_ time: Double, _ period: Double) -> Double {
        guard time - beat < 1 else { return time }
        let next = beat + max(1, ((time - beat) / period + 0.2).rounded()) * period * (1 + 1e-6), late = time - next
        let even = late > 0 ? next + late * Self.pull : late < period * -0.4 ? next - period * 0.08 : next
        return even - time < period ? even : max(beat, time)
    }

    public static func currentChanged() { LoomPlatformScreens.changed() }

    private func deliver(_ time: Double, even: Double) {
        (stepped, beat, target) = (time, even, max(target, even + period))
        let links = self.links
        guard !links.isEmpty else { return }
        isStepping = true
        for link in links where link.isValid && even - link.last >= gap(after: link) && (link.last < 0 || target > link.target) {
            let previous = link.target
            (link.last, link.target) = (even, target)
            link.step(LoomFrameTick(timestamp: min(previous, target), target: target, duration: period))
        }
        isStepping = false
        ask(from: time)
    }

    private func settle() {
        guard !isStepping else { return }
        prune()
        guard isRunning else { return rest() }
        observe()
        request(0)
    }

    private func ask(from time: Double) {
        prune()
        let waits = links.map { link in
            let wanted = gap(after: link)
            return wanted == 0 ? 0 : max(0, link.last + wanted - (refresh ?? 0) * 0.1 + Self.wakesEarly - time)
        }
        guard let wait = waits.min() else { return rest() }
        request(wait)
    }

    private func prune() { references.removeAll { $0.link?.isValid != true } }

    private func rest() {
        guard let watch else { return }
        watch.cancel()
        self.watch = nil
        request(.infinity)
    }

    private func observe() {
        guard watch == nil else { return }
        stepped = now()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + Self.patience, repeating: Self.patience, leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.stepWithoutFrames() }
        timer.resume()
        watch = timer
    }

    func stepWithoutFrames() {
        let time = now(), shortest = links.map { gap(after: $0) }.min() ?? 0
        guard time - stepped >= max(Self.patience * 0.95, shortest + Self.patience / 2) else { return }
        LoomPlatformScreens.changed()
        deliver(time, even: max(beat, time))
    }
}

enum LoomPlatformScreens {
    static let givesPassedTime = true
    static var current: LoomFrameScreen? { LoomWindowFrames.current() }
    private static var observers: [Int: () -> Void] = [:]
    private static var observed = 0

    static func observe(_ changed: @escaping () -> Void) -> () -> Void {
        observed += 1
        let id = observed
        observers[id] = changed
        return { observers[id] = nil }
    }

    static func changed() { observers.sorted { $0.key < $1.key }.forEach { $0.value() } }
}
#endif
