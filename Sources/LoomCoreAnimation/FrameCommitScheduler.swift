import Foundation

public struct LoomAnimationTimingTrack: Equatable, Sendable {
    public let repeatCount: Double
    public let repeatDuration: Double
    public let autoreverses: Bool
    public let speed: Double
    public let startTime: Double?
    public let duration: Double

    public init(repeatCount: Double, repeatDuration: Double, autoreverses: Bool, speed: Double, startTime: Double?, duration: Double) {
        self.repeatCount = repeatCount
        self.repeatDuration = repeatDuration
        self.autoreverses = autoreverses
        self.speed = speed
        self.startTime = startTime
        self.duration = duration
    }

    package static func end(of tracks: [LoomAnimationTimingTrack], now: Double) -> Double? {
        var end = now
        for track in tracks {
            guard track.repeatCount == 0, track.repeatDuration == 0, !track.autoreverses, track.speed > 0 else { return nil }
            end = max(end, (track.startTime ?? now) + track.duration / track.speed)
        }
        return end
    }
}

public struct LoomFrameCommitScheduler {
    public struct TimedWork {
        public let due: Double
        public let needed: () -> Bool
        public let work: () -> Void

        public init(due: Double, if needed: @escaping () -> Bool = { true }, work: @escaping () -> Void) {
            self.due = due
            self.needed = needed
            self.work = work
        }
    }

    public struct EndResult {
        public let releaseRetired: Bool
        public let timedWork: [TimedWork]
        public let shouldScheduleDrain: Bool
    }

    public enum FrameDecision: Equatable {
        case nested
        case topLevel(shouldBracket: Bool)
    }

    private var deliveries: [() -> Void] = []
    private var hostWork: [() -> Void] = []
    private var refreshesShaders = false
    private var frameWork: [() -> Void] = []
    private var timedWork: [TimedWork] = []
    private var frames = 0
    private var drainScheduled = false
    private var steppedSinceTick = false
    private var depth = 0

    public init() {}

    public var defers: Bool { frames > 0 }
    public var inFrame: Bool { depth > 0 }
    public var hasPending: Bool { !deliveries.isEmpty || !frameWork.isEmpty || !hostWork.isEmpty }
    public var pendingTimedCount: Int { timedWork.count }

    public func queuesHostWork(isMainThread: Bool) -> Bool {
        isMainThread && ((frames > 0 && depth == 0) || !hostWork.isEmpty)
    }

    public mutating func beginFrames() {
        frames += 1
    }

    public mutating func endFrames() -> EndResult {
        frames -= 1
        var released = false
        var takenTimed: [TimedWork] = []
        if frames == 0 {
            released = true
            swap(&takenTimed, &timedWork)
        }
        var shouldScheduleDrain = false
        if frames == 0, hasPending, !drainScheduled {
            drainScheduled = true
            shouldScheduleDrain = true
        }
        return EndResult(releaseRetired: released, timedWork: takenTimed, shouldScheduleDrain: shouldScheduleDrain)
    }

    public mutating func finishScheduledDrain() -> Bool {
        drainScheduled = false
        return frames == 0 && hasPending
    }

    public mutating func enqueueDelivery(refreshingShaders: Bool = false, _ action: @escaping () -> Void) -> Bool {
        guard frames > 0 || !deliveries.isEmpty else { return false }
        deliveries.append(action)
        if refreshingShaders { refreshesShaders = true }
        return true
    }

    public mutating func enqueueHostWork(isMainThread: Bool, _ action: @escaping () -> Void) -> Bool {
        guard queuesHostWork(isMainThread: isMainThread) else { return false }
        hostWork.append(action)
        return true
    }

    public mutating func deferWork(_ work: @escaping () -> Void) -> Bool {
        guard frames > 0 else { return false }
        frameWork.append(work)
        return true
    }

    public mutating func scheduleInNextFrame(now: Double, if needed: @escaping () -> Bool = { true }, _ work: @escaping () -> Void) -> Bool {
        guard frames > 0 else { return false }
        var index = timedWork.endIndex
        while index > timedWork.startIndex, timedWork[index - 1].due > now { index -= 1 }
        timedWork.insert(TimedWork(due: now, if: needed, work: work), at: index)
        return true
    }

    public mutating func restore(_ work: [TimedWork]) {
        timedWork = work + timedWork
    }

    public mutating func takeDueWork(now: Double) -> [() -> Void] {
        guard !timedWork.isEmpty else { return [] }
        var due: [() -> Void] = []
        timedWork.removeAll { item in
            guard item.due <= now else { return false }
            due.append { if item.needed() { item.work() } }
            return true
        }
        return due
    }

    public mutating func enterFrame(bracket: Bool = false, drains: Bool = true) -> FrameDecision {
        guard depth == 0, drains else {
            depth += 1
            return .nested
        }
        steppedSinceTick = true
        depth += 1
        return .topLevel(shouldBracket: bracket || hasPending)
    }

    public mutating func exitFrame() {
        depth -= 1
    }

    public func shouldBracketTick(active: Bool) -> Bool {
        active || (!steppedSinceTick && hasPending)
    }

    public mutating func finishTick() {
        steppedSinceTick = false
    }

    public mutating func takeFrameWork() -> [() -> Void] {
        guard !frameWork.isEmpty else { return [] }
        var taken: [() -> Void] = []
        swap(&taken, &frameWork)
        return taken
    }

    public mutating func takeHostWork() -> [() -> Void] {
        guard !hostWork.isEmpty else { return [] }
        var taken: [() -> Void] = []
        swap(&taken, &hostWork)
        return taken
    }

    public mutating func takeDeliveries() -> (deliveries: [() -> Void], refreshesShaders: Bool) {
        guard !deliveries.isEmpty else { return ([], false) }
        var taken: [() -> Void] = []
        swap(&taken, &deliveries)
        let shaders = refreshesShaders
        refreshesShaders = false
        return (taken, shaders)
    }
}
