/// How long and how often a document may animate. Decided once by the trust of the document; LoomUI (the Mac) and
/// LoomDesktop (Linux and Windows) both ask here, so that `.keyframes(duration: 60, repeat: 1000)` or `.animation(1000)`
/// of an untrusted document stops at the same point on every platform.
public struct LoomMotionLimits: Equatable {
    /// The most seconds that a duration, a delay, a settle or a start of an animation may take.
    public let duration: Double
    /// The most repeats of a timeline.
    public let repeats: Float

    public init(duration: Double, repeats: Float) {
        self.duration = duration
        self.repeats = repeats
    }

    public static let untrusted = LoomMotionLimits(duration: 10, repeats: 100)
    public static let trusted = LoomMotionLimits(duration: 600, repeats: .infinity)

    public static func of(_ trust: LoomTrust) -> LoomMotionLimits { trust == .untrusted ? untrusted : trusted }

    /// The seconds of `.animation(seconds)` and of any other plain duration.
    public func seconds(_ seconds: Double) -> Double { LoomKeyframeMirrorSampling.clampedDuration(seconds, maximum: duration) }

    /// When a view's own clock starts (`beginTime`): not before now, not later than the limit.
    public func begin(_ seconds: Double) -> Double { min(max(0, seconds), duration) }

    /// The timeline as it may play: its duration, its delay, its settle and its repeats cut to the limits.
    public func limited(_ frames: LoomKeyframes) -> LoomKeyframes {
        var limited = frames
        limited.duration = LoomKeyframeMirrorSampling.clampedDuration(frames.duration, maximum: duration)
        limited.delay = LoomKeyframeMirrorSampling.clampedDelay(frames.delay, maximum: duration)
        limited.settle = min(frames.settle, duration)
        limited.repeatCount = LoomKeyframeMirrorSampling.clampedRepeats(frames.repeatCount, maximum: repeats)
        return limited
    }

    /// A curve as it may play. A spring settles in about 22 times its response (a response of 3600 s would play for
    /// hours), so a spring that would play longer than the limit is cut at it: it runs on its own physics for `duration`
    /// seconds and ends there. Curves that end sooner are returned as they are.
    public func limited(_ curve: LoomCurve) -> LoomCurve {
        guard case let .spring(mass, stiffness, damping, 0) = curve.kind, curve.playingDuration > duration else { return curve }
        var cut = curve
        cut.kind = .spring(mass: mass, stiffness: stiffness, damping: damping, springDuration: duration)
        cut.duration = duration
        return cut
    }
}
