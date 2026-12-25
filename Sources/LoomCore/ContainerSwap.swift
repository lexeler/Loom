import Foundation
import LoomCoreAnimation

public enum LoomSwapMove: Hashable {
    public enum Edge { case left, right, top, bottom }

    public struct Pose: Equatable {
        public let x: Double
        public let y: Double
        public let opacity: Double
    }

    case fade
    case push(from: Edge)
    case moveIn(from: Edge)

    public func poses(at progress: Double, across size: CGSize) -> (old: Pose, new: Pose) {
        let left = 1 - progress
        switch self {
        case .fade:
            return (Pose(x: 0, y: 0, opacity: left), Pose(x: 0, y: 0, opacity: progress))
        case let .push(edge):
            let way = edge.way(across: size), gone = (way * progress).rounded()
            return (edge.pose(-gone, opacity: 2 * left), edge.pose(way - gone, opacity: 2 * progress))
        case let .moveIn(edge):
            let way = edge.way(across: size), gone = (way * progress).rounded()
            return (edge.pose(0, opacity: 2 * left), edge.pose(way - gone, opacity: 2 * progress))
        }
    }
}

private extension LoomSwapMove.Edge {
    func way(across size: CGSize) -> Double { Double(self == .left || self == .right ? size.width : size.height) }

    func pose(_ distance: Double, opacity: Double) -> LoomSwapMove.Pose {
        let opacity = min(1, opacity)
        switch self {
        case .left: return LoomSwapMove.Pose(x: -distance, y: 0, opacity: opacity)
        case .right: return LoomSwapMove.Pose(x: distance, y: 0, opacity: opacity)
        case .top: return LoomSwapMove.Pose(x: 0, y: -distance, opacity: opacity)
        case .bottom: return LoomSwapMove.Pose(x: 0, y: distance, opacity: opacity)
        }
    }
}

public struct LoomChildSwap {
    public struct Card: Equatable {
        public let showsOld: Bool
        public let degrees: Double
        public let scale: Double
        public let shade: Double
    }

    public static let perspective = 650.0

    public let flips: Bool
    private let transition: LoomContentTransition
    private let start: Double

    public init?(_ name: String, animation: Double, rightToLeft: Bool, interruptsFlip: Bool, at time: Double) {
        guard !name.isEmpty else { return nil }
        flips = name == "flip" || name == "flipOrFade" && !interruptsFlip
        transition = flips ? LoomContentTransition(.fade, LoomCardFlipCurve.duration) : .container(name, animation: animation, rightToLeft: rightToLeft)
        start = time
    }

    public var move: LoomSwapMove { transition.move }

    public func isRunning(at time: Double) -> Bool { time < start + transition.duration }

    public func progress(at time: Double) -> Double { transition.progress(at: time - start) }

    public func card(at time: Double) -> Card? {
        guard flips else { return nil }
        let progress = progress(at: time), showsOld = progress < 0.5
        let angles = LoomCardFlipCurve.faceRotationAngles(isOutgoing: showsOld)
        return Card(showsOld: showsOld, degrees: (angles.from + (angles.to - angles.from) * progress) * 180 / .pi,
                    scale: LoomCardFlipCurve.scale(at: progress), shade: LoomCardFlipCurve.shade(at: progress))
    }
}
