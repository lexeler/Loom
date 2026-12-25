import Foundation

public enum LoomStepSliderMotion {
    package enum Lens: Equatable {
        case unchanged
        case remove
        case update
    }

    package static let settle = LoomCurve(kind: .bezier(0.5, 1 + 0.4 / 3, 1, 1), duration: 0.35, delay: 0)
    public static let applyDelay: TimeInterval = 0.42
    package static let commitHold: TimeInterval = 1
    package static let lensDuration: TimeInterval = 0.4
    package static let fadeDuration: TimeInterval = 0.2
    package static let sampleTimes = (0...60).map { Double($0) / 60 }
    fileprivate static let samples = sampleTimes.map { CGFloat(settle.progress(at: $0 * settle.duration)) }
}

public struct LoomStepSliderSettle: Equatable {
    package struct DotTrack: Equatable {
        package var passed: [Bool] = []
        package var times: [Double] = [0]
    }

    package let from: CGFloat
    package let to: CGFloat
    package let begin: TimeInterval

    package init(from: CGFloat, to: CGFloat, begin: TimeInterval) {
        self.from = from
        self.to = to
        self.begin = begin
    }

    package var positions: [CGFloat] { LoomStepSliderMotion.samples.map { from + (to - from) * $0 } }

    package func position(at time: TimeInterval) -> CGFloat {
        from + (to - from) * CGFloat(LoomStepSliderMotion.settle.progress(at: time - begin))
    }

    package func dotTrack(_ index: Int) -> DotTrack? {
        var track = DotTrack()
        for (time, position) in zip(LoomStepSliderMotion.sampleTimes, positions) {
            let passed = LoomStepSliderGeometry.isPassed(index, at: position)
            guard track.passed.last != passed else { continue }
            if !track.passed.isEmpty { track.times.append(time) }
            track.passed.append(passed)
        }
        guard track.passed.count > 1 else { return nil }
        track.times.append(1)
        return track
    }
}

public struct LoomStepSliderState {
    public struct Release: Equatable {
        package let from: CGFloat
        public let index: Int
        public let changes: Bool

        package init(from: CGFloat, index: Int, changes: Bool) {
            self.from = from
            self.index = index
            self.changes = changes
        }
    }

    private struct Press {
        var position: CGFloat
        let lifted: Bool
    }

    public private(set) var current = 0
    private var settle: LoomStepSliderSettle?
    private var press: Press?
    private var committed: (value: Int, until: TimeInterval)?
    private var reported: Int?
    private var hostCurrent = 0
    private var count = 0
    private var shown = false

    public init() {}

    package var tracking: Bool { press != nil }
    package var lifted: Bool { press?.lifted == true }
    package var dragPosition: CGFloat? { press?.position }
    public var target: CGFloat { press?.position ?? CGFloat(current) }
    public var heldUntil: TimeInterval? { committed?.until }

    package func lens(installed: Bool, reduceMotion: Bool, enabled: @autoclosure () -> Bool) -> LoomStepSliderMotion.Lens {
        guard !reduceMotion else { return .remove }
        guard lifted || installed else { return .unchanged }
        guard count > 0, enabled() else { return .remove }
        return .update
    }

    public func position(at time: TimeInterval) -> CGFloat { settle?.position(at: time) ?? target }

    public func settle(at time: TimeInterval) -> LoomStepSliderSettle? {
        settle.flatMap { time < $0.begin + LoomStepSliderMotion.settle.duration ? $0 : nil }
    }

    public mutating func show(_ value: Double, count: Int, changed: Bool, at time: TimeInterval) -> Bool {
        self.count = count
        hostCurrent = LoomStepSliderGeometry.index(of: value, count: count)
        var next = hostCurrent
        if let held = committed {
            if hostCurrent == held.value || time > held.until || held.value >= count { committed = nil } else { next = held.value }
        }
        if committed == nil, !tracking { reported = nil }
        guard changed || next != current || !shown else { return false }
        shown = true
        current = next
        if !tracking { settle = nil }
        return true
    }

    public mutating func press(at point: CGPoint, in geometry: LoomStepSliderGeometry, lifts: Bool, reduceMotion: Bool, time: TimeInterval) -> CGFloat? {
        guard geometry.count > 0, geometry.pressArea.contains(point) else { return nil }
        let from = position(at: time)
        committed = nil
        press = Press(position: geometry.position(atX: point.x), lifted: lifts && !reduceMotion)
        current = LoomStepSliderGeometry.index(of: Double(target), count: count)
        move(from: from, reduceMotion: reduceMotion, time: time)
        return from
    }

    public mutating func drag(toX x: CGFloat, in geometry: LoomStepSliderGeometry) -> Bool {
        guard tracking, geometry.count > 0 else { return false }
        settle = nil
        press?.position = geometry.position(atX: x)
        current = LoomStepSliderGeometry.index(of: Double(target), count: count)
        return true
    }

    public mutating func release(reduceMotion: Bool, time: TimeInterval) -> Release? {
        guard tracking else { return nil }
        guard count > 0 else {
            _ = cancelPress()
            return nil
        }
        let from = position(at: time)
        current = LoomStepSliderGeometry.index(of: Double(target), count: count)
        press = nil
        move(from: from, reduceMotion: reduceMotion, time: time)
        let changes = hostCurrent != current || (reported ?? current) != current
        committed = changes ? (current, time + LoomStepSliderMotion.applyDelay + LoomStepSliderMotion.commitHold) : nil
        return Release(from: from, index: current, changes: changes)
    }

    package mutating func cancelPress() -> Bool {
        guard tracking else { return false }
        press = nil
        current = hostCurrent
        settle = nil
        return true
    }

    package mutating func dropCommit() { committed = nil }

    public mutating func report(_ index: Int) { reported = index }

    public mutating func step(_ delta: Int) -> Int? {
        guard count > 0 else { return nil }
        let next = min(count - 1, max(0, current + delta))
        guard next != current else { return nil }
        committed = nil
        current = next
        settle = nil
        return next
    }

    private mutating func move(from position: CGFloat, reduceMotion: Bool, time: TimeInterval) {
        settle = abs(position - target) > 0.001 && !reduceMotion ? LoomStepSliderSettle(from: position, to: target, begin: time) : nil
    }
}
