import Foundation
import LoomCore

public enum LoomDrawerCurvePlan: Equatable, Sendable {
    case linear
    case easeIn
    case easeOut
    case easeInOut
    case cubic(Float, Float, Float, Float)

    public static let easeOutCirc = LoomDrawerCurvePlan.cubic(0, 0.55, 0.45, 1)
    public static let easeInCirc = LoomDrawerCurvePlan.cubic(0.55, 0, 1, 0.45)

    var timing: LoomTiming {
        switch self {
        case .linear: return .named("linear")
        case .easeIn: return .named("easeIn")
        case .easeOut: return .named("easeOut")
        case .easeInOut: return .named("easeInOut")
        case let .cubic(x1, y1, x2, y2): return .bezier(Double(x1), Double(y1), Double(x2), Double(y2))
        }
    }
}

public struct LoomDrawerMotionPlan: Equatable, Sendable {
    public var duration: TimeInterval
    public var enter: LoomDrawerCurvePlan
    public var exit: LoomDrawerCurvePlan
    public var scrimEnter: LoomDrawerCurvePlan
    public var scrimExit: LoomDrawerCurvePlan

    public init(
        duration: TimeInterval,
        enter: LoomDrawerCurvePlan,
        exit: LoomDrawerCurvePlan,
        scrimEnter: LoomDrawerCurvePlan? = nil,
        scrimExit: LoomDrawerCurvePlan? = nil
    ) {
        self.duration = duration.isFinite ? max(0, duration) : 0
        self.enter = enter
        self.exit = exit
        self.scrimEnter = scrimEnter ?? enter
        self.scrimExit = scrimExit ?? exit
    }

    public static func named(_ curve: String?, milliseconds: Double? = nil) -> LoomDrawerMotionPlan {
        let raw = (milliseconds ?? 230) / 1000
        let duration = raw.isFinite ? max(0, raw) : 0
        switch curve {
        case "easeOutCirc":
            return LoomDrawerMotionPlan(duration: duration, enter: .easeOutCirc, exit: .easeOutCirc, scrimEnter: .easeOutCirc, scrimExit: .linear)
        case "desktop":
            return LoomDrawerMotionPlan(duration: duration, enter: .cubic(0.16, 0.72, 0.24, 1), exit: .cubic(0.4, 0, 0.8, 0.4))
        case "easeInOut":
            return LoomDrawerMotionPlan(duration: duration, enter: .easeInOut, exit: .easeInOut)
        case "easeOut":
            return LoomDrawerMotionPlan(duration: duration, enter: .easeOut, exit: .easeOut)
        default:
            return LoomDrawerMotionPlan(duration: duration, enter: .easeOut, exit: .easeIn)
        }
    }

    func curves(entering: Bool) -> (slide: LoomDrawerCurvePlan, scrim: LoomDrawerCurvePlan) {
        entering ? (enter, scrimEnter) : (exit, scrimExit)
    }

    public func effectiveDuration(reducesMotion: Bool) -> TimeInterval {
        reducesMotion ? 0 : duration
    }

    public enum KeyDisposition: Equatable, Sendable {
        case passThrough
        case dismiss
        case swallow
    }

    public static func keyDisposition(isClosing: Bool, sameWindow: Bool, keyCode: UInt16, hasCommand: Bool) -> KeyDisposition {
        guard !isClosing, sameWindow else { return .passThrough }
        if keyCode == 53 { return .dismiss }
        if hasCommand { return .passThrough }
        return .swallow
    }
}
