import Foundation
import LoomCore

struct LoomPaging {
    enum Step {
        case none
        case begin(CGFloat)
        case track(CGFloat)
        case cancel
        case release(velocity: CGFloat)
    }

    static let settleDuration: TimeInterval = LoomPagingState.settleDuration
    static let velocityWindow: TimeInterval = LoomPagingState.velocityWindow
    static let switchVelocity: CGFloat = CGFloat(LoomPagingState.switchVelocity)
    static let switchFraction: CGFloat = CGFloat(LoomPagingState.switchFraction)

    private var state = LoomPagingState()
    var selectedAtStart: Int?

    var isPaging: Bool { state.isPaging }

    mutating func reset() {
        state.reset()
        selectedAtStart = nil
    }

    mutating func handle(_ event: LoomInputEvent, inverted: Bool, canBegin: (CGFloat) -> Bool) -> (consumed: Bool, step: Step) {
        let phase = event.eventPhase, momentum = event.eventMomentum
        let result = state.handle(
            momentumActive: !momentum.isEmpty,
            momentumEnded: momentum.contains(.ended) || momentum.contains(.cancelled),
            phaseEmpty: phase.isEmpty,
            phaseBegins: phase.contains(.mayBegin) || phase.contains(.began),
            phaseBegan: phase.contains(.began),
            phaseEnded: phase.contains(.ended),
            phaseCancelled: phase.contains(.cancelled),
            scrollingDeltaX: Double(event.scrollingDeltaX),
            scrollingDeltaY: Double(event.scrollingDeltaY),
            timestamp: event.timestamp,
            inverted: inverted,
            canBegin: { canBegin(CGFloat($0)) }
        )
        let step: Step = switch result.step {
        case .none: .none
        case let .begin(delta): .begin(CGFloat(delta))
        case let .track(delta): .track(CGFloat(delta))
        case .cancel: .cancel
        case let .release(velocity): .release(velocity: CGFloat(velocity))
        }
        return (result.consumed, step)
    }

    static func velocity(at timestamp: TimeInterval, samples: [(timestamp: TimeInterval, delta: CGFloat)]) -> CGFloat {
        CGFloat(LoomPagingState.velocity(at: timestamp, samples: samples.map { LoomPagingState.Sample(timestamp: $0.timestamp, delta: Double($0.delta)) }))
    }

    static func offset(_ offset: CGFloat, adding delta: CGFloat, selected: Int, count: Int, width: CGFloat) -> CGFloat {
        CGFloat(LoomPagingState.offset(Double(offset), adding: Double(delta), selected: selected, count: count, width: Double(width)))
    }

    static func neighbor(of selected: Int, offset: CGFloat) -> Int? {
        LoomPagingState.neighbor(of: selected, offset: Double(offset))
    }

    mutating func releaseTarget(selected: Int, count: Int, disabled: Bool, offset: CGFloat, width: CGFloat, velocity: CGFloat) -> Int {
        defer { selectedAtStart = nil }
        return LoomPagingState.releaseTarget(
            startedAt: selectedAtStart, selected: selected, count: count, disabled: disabled,
            offset: Double(offset), width: Double(width), velocity: Double(velocity)
        )
    }
}
