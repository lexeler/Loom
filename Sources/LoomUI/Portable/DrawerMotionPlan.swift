import Foundation
import LoomCore

extension LoomTiming {
    static let linear = LoomTiming.named("linear")
    static let easeIn = LoomTiming.named("easeIn")
    static let easeOut = LoomTiming.named("easeOut")
    static let easeInOut = LoomTiming.named("easeInOut")
    static let easeOutCirc = LoomTiming.bezier(0, 0.55, 0.45, 1)
}

public struct LoomDrawerMotionPlan: Equatable, Sendable {
    public var duration: TimeInterval
    public var enter: LoomTiming
    public var exit: LoomTiming
    public var scrimEnter: LoomTiming
    public var scrimExit: LoomTiming

    public init(
        duration: TimeInterval,
        enter: LoomTiming,
        exit: LoomTiming,
        scrimEnter: LoomTiming? = nil,
        scrimExit: LoomTiming? = nil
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
            return LoomDrawerMotionPlan(duration: duration, enter: .bezier(0.16, 0.72, 0.24, 1), exit: .bezier(0.4, 0, 0.8, 0.4))
        case "easeInOut":
            return LoomDrawerMotionPlan(duration: duration, enter: .easeInOut, exit: .easeInOut)
        case "easeOut":
            return LoomDrawerMotionPlan(duration: duration, enter: .easeOut, exit: .easeOut)
        default:
            return LoomDrawerMotionPlan(duration: duration, enter: .easeOut, exit: .easeIn)
        }
    }

    func curves(entering: Bool) -> (slide: LoomTiming, scrim: LoomTiming) {
        entering ? (enter, scrimEnter) : (exit, scrimExit)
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
