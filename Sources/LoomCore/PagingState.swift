import Foundation

public struct LoomPagingState {
    public enum Step: Equatable {
        case none
        case begin(Double)
        case track(Double)
        case cancel
        case release(velocity: Double)
    }

    public enum Axis: Equatable {
        case undecided
        case horizontal
        case vertical
    }

    public struct Sample: Equatable {
        public let timestamp: TimeInterval
        public let delta: Double

        public init(timestamp: TimeInterval, delta: Double) {
            self.timestamp = timestamp
            self.delta = delta
        }
    }

    private struct Gesture {
        var axis: Axis = .undecided
        var beganPassedThrough = false
        var samples: [Sample] = []
    }

    public static let settleDuration: Double = 0.4
    public static let velocityWindow: TimeInterval = 0.1
    public static let switchVelocity: Double = 180
    public static let switchFraction: Double = 0.35

    private var gesture: Gesture?
    private var swallowsMomentum = false

    public init() {}

    public var isPaging: Bool { gesture?.axis == .horizontal }

    public mutating func reset() {
        gesture = nil
        swallowsMomentum = false
    }

    public static func fingerDelta(scrollingDeltaX: Double, inverted: Bool) -> Double {
        inverted ? scrollingDeltaX : -scrollingDeltaX
    }

    public mutating func handle(
        momentumActive: Bool,
        momentumEnded: Bool,
        phaseEmpty: Bool,
        phaseBegins: Bool,
        phaseBegan: Bool,
        phaseEnded: Bool,
        phaseCancelled: Bool,
        scrollingDeltaX: Double,
        scrollingDeltaY: Double,
        timestamp: TimeInterval,
        inverted: Bool,
        canBegin: (Double) -> Bool
    ) -> (consumed: Bool, step: Step) {
        if momentumActive {
            guard swallowsMomentum else { return (false, .none) }
            if momentumEnded { swallowsMomentum = false }
            return (true, .none)
        }
        if phaseEmpty { return (false, .none) }
        if phaseBegins {
            swallowsMomentum = false
            gesture = Gesture()
        }
        guard let axis = gesture?.axis else { return (false, .none) }
        let isEnd = phaseEnded || phaseCancelled
        switch axis {
        case .undecided:
            if isEnd {
                gesture = nil
                return (false, .none)
            }
            if scrollingDeltaX == 0 && scrollingDeltaY == 0 {
                if phaseBegan { gesture?.beganPassedThrough = true }
                return (false, .none)
            }
            let delta = Self.fingerDelta(scrollingDeltaX: scrollingDeltaX, inverted: inverted)
            if abs(scrollingDeltaX) > abs(scrollingDeltaY), canBegin(delta) {
                gesture?.axis = .horizontal
                gesture?.samples.append(Sample(timestamp: timestamp, delta: delta))
                return (true, .begin(delta))
            }
            gesture?.axis = .vertical
            return (false, .none)
        case .vertical:
            if isEnd { gesture = nil }
            return (false, .none)
        case .horizontal:
            if isEnd, let current = gesture {
                gesture = nil
                swallowsMomentum = true
                let consumed = !current.beganPassedThrough
                if phaseCancelled { return (consumed, .cancel) }
                return (consumed, .release(velocity: Self.velocity(at: timestamp, samples: current.samples)))
            }
            let delta = Self.fingerDelta(scrollingDeltaX: scrollingDeltaX, inverted: inverted)
            gesture?.samples.append(Sample(timestamp: timestamp, delta: delta))
            return (true, .track(delta))
        }
    }

    public static func velocity(at timestamp: TimeInterval, samples: [Sample]) -> Double {
        let recent = samples.filter { timestamp - $0.timestamp <= velocityWindow }
        guard let first = recent.first else { return 0 }
        let span = max(timestamp - first.timestamp, 1.0 / 60.0)
        return recent.reduce(0) { $0 + $1.delta } / span
    }

    public static func offset(_ offset: Double, adding delta: Double, selected: Int, count: Int, width: Double) -> Double {
        let minOffset: Double = selected == count - 1 ? 0 : -width
        let maxOffset: Double = selected == 0 ? 0 : width
        return min(max(offset + delta, minOffset), maxOffset)
    }

    public static func neighbor(of selected: Int, offset: Double) -> Int? {
        offset > 0 ? selected - 1 : (offset < 0 ? selected + 1 : nil)
    }

    public static func target(selected: Int, offset: Double, width: Double, velocity: Double) -> Int {
        guard offset != 0 else { return selected }
        let neighbor = offset > 0 ? selected - 1 : selected + 1
        if abs(velocity) > switchVelocity {
            return (velocity > 0) == (offset > 0) ? neighbor : selected
        }
        return abs(offset) > width * switchFraction ? neighbor : selected
    }

    public static func releaseTarget(startedAt: Int?, selected: Int, count: Int, disabled: Bool, offset: Double, width: Double, velocity: Double) -> Int {
        guard !disabled, startedAt == selected, selected >= 0, selected < count, width > 0 else { return selected }
        let destination = target(selected: selected, offset: offset, width: width, velocity: velocity)
        return (0..<count).contains(destination) ? destination : selected
    }
}
