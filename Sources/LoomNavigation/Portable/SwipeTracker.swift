import CLoomBridge
import Foundation
import LoomCore

public struct LoomSwipeTracker: Equatable {
    public enum Direction: Equatable { case back, forward }
    public enum Phase: UInt8, Equatable { case began = 1, changed, committed, cancelled }

    struct Scroll { let phase: LoomEventPhase, deltaX: CGFloat, deltaY: CGFloat, time: TimeInterval }

    public static let commitFraction: CGFloat = 0.25, flingWindow: TimeInterval = 0.08
    public static let flingMinimumDistance: CGFloat = 36, flingMinimumVelocity: CGFloat = 600, flingProjection: CGFloat = 0.10

    public let direction: Direction
    public private(set) var distance: CGFloat = 0, phase = Phase.began, velocity: CGFloat = 0
    public var moved: Bool { loomRustControls ? loom_nav_moved(phase.rawValue) : phase != .began }
    private var lastTime: TimeInterval

    public static func fingerDelta(scrollingDeltaX: CGFloat, inverted: Bool, rightToLeft: Bool) -> CGFloat {
        if loomRustControls { return loom_swipe_delta(scrollingDeltaX, inverted, rightToLeft) }
        return inverted != rightToLeft ? scrollingDeltaX : -scrollingDeltaX
    }

    public static func isConsumed<Node: AnyObject>(at point: CGPoint, startingAt hit: Node?, parent: KeyPath<Node, Node?>) -> Bool {
        guard let hit else { return false }
        return sequence(first: hit, next: { $0[keyPath: parent] }).contains {
            ($0 as? LoomHorizontalScrollConsumer)?.consumesHorizontalScroll(atWindowPoint: point) == true
        }
    }

    public static func begins(scrollingDeltaX: CGFloat, scrollingDeltaY: CGFloat) -> Bool {
        loomRustControls ? loom_swipe_begins(scrollingDeltaX, scrollingDeltaY) : scrollingDeltaY == 0 && scrollingDeltaX != 0
    }

    public init(fingerDelta: CGFloat, at time: TimeInterval) {
        direction = (loomRustControls ? loom_nav_backward(fingerDelta, time) : fingerDelta > 0) ? .back : .forward
        lastTime = time
    }

    init?(_ scroll: Scroll, inverted: Bool, rightToLeft: Bool) {
        if loomRustControls {
            let result = loom_nav_advance(.init(), 0, UInt64(scroll.phase.rawValue), scroll.deltaX, scroll.deltaY, scroll.time, inverted, rightToLeft, 0, false)
            guard result.phase != 0 else { return nil }
            (direction, lastTime) = (result.back ? .back : .forward, result.time); return
        }
        guard scroll.phase == .began, Self.begins(scrollingDeltaX: scroll.deltaX, scrollingDeltaY: scroll.deltaY) else { return nil }
        (direction, lastTime) = (Self.fingerDelta(scrollingDeltaX: scroll.deltaX, inverted: inverted, rightToLeft: rightToLeft) > 0 ? .back : .forward, scroll.time)
    }

    func advanced(by scroll: Scroll?, inverted: Bool, rightToLeft: Bool, width: CGFloat, flings: Bool) -> Self? {
        if loomRustControls {
            let next = loom_nav_advance(sample, phase.rawValue, UInt64(scroll?.phase.rawValue ?? .max), Double(scroll?.deltaX ?? 0), Double(scroll?.deltaY ?? 0), scroll?.time ?? 0, inverted, rightToLeft, width, flings)
            guard let phase = Phase(rawValue: next.phase) else { return nil }
            var result = self
            (result.distance, result.velocity, result.lastTime, result.phase) = (CGFloat(next.distance), CGFloat(next.velocity), next.time, phase)
            return result
        }
        guard let scroll else { return aborted }
        switch scroll.phase {
        case .ended, .cancelled:
            return ending(width: width, at: scroll.time, cancelled: scroll.phase == .cancelled, flings: flings)
        case .changed:
            var result = self
            result.track(fingerDelta: Self.fingerDelta(scrollingDeltaX: scroll.deltaX, inverted: inverted, rightToLeft: rightToLeft), at: scroll.time)
            return result
        default:
            return nil
        }
    }

    private var sample: LoomSwipeSample { .init(distance: distance, velocity: velocity, time: lastTime, back: direction == .back, moved: moved) }

    public mutating func track(fingerDelta: CGFloat, at time: TimeInterval) {
        guard phase == .began || phase == .changed else { return }
        if loomRustControls {
            let step = loom_swipe_track(sample, fingerDelta, time)
            (distance, velocity, lastTime, phase) = (step.distance, step.velocity, step.time, .changed)
            return
        }
        if moved { distance += direction == .back ? fingerDelta : -fingerDelta }
        else { (phase, distance) = (.changed, 0) }
        if time > lastTime {
            let elapsed = time - lastTime
            let sample = fingerDelta / max(1.0 / 120, elapsed)
            velocity = elapsed < 0.1 ? (velocity + sample) / 2 : 0
        }
        lastTime = time
    }

    public mutating func settle(at available: CGFloat) {
        if loomRustControls { distance = loom_nav_settle(sample, phase.rawValue, available) }
        else if phase == .began || phase == .changed { distance = available }
    }

    public func ending(width: CGFloat, at time: TimeInterval, cancelled: Bool, flings: Bool) -> Self {
        var result = self
        if loomRustControls { result.phase = Phase(rawValue: loom_nav_end(sample, phase.rawValue, width, time, cancelled, flings)) ?? .cancelled }
        else if phase == .began || phase == .changed { result.phase = shouldCommit(width: width, at: time, cancelled: cancelled, flings: flings) ? .committed : .cancelled }
        return result
    }

    public var aborted: Self { var result = self; result.phase = .cancelled; return result }

    public func shouldCommit(width: CGFloat, at time: TimeInterval, cancelled: Bool, flings: Bool) -> Bool {
        if loomRustControls { return loom_swipe_commit(sample, width, time, cancelled, flings) }
        guard width.isFinite, width > 0, distance.isFinite else { return false }
        let threshold = width * Self.commitFraction
        guard flings else { return abs(distance) > threshold }
        guard !cancelled, distance > 0 else { return false }
        if distance > threshold { return true }
        guard time - lastTime < Self.flingWindow, distance >= Self.flingMinimumDistance else { return false }
        let speed = direction == .back ? velocity : -velocity
        return speed > Self.flingMinimumVelocity && distance + speed * Self.flingProjection > threshold
    }
}
