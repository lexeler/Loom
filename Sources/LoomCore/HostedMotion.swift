import Foundation
import LoomGeometry

package struct LoomSlide: Equatable {
    package let direction: CGPoint
    package let fade: Bool

    package init?(_ name: Substring) {
        var base = name
        var fade = false
        if base.hasSuffix("Fade") {
            base = base.dropLast(4)
            fade = true
        }
        switch base {
        case "slideRight": direction = CGPoint(x: 1, y: 0)
        case "slideLeft": direction = CGPoint(x: -1, y: 0)
        case "slideBottom": direction = CGPoint(x: 0, y: 1)
        case "slideTop": direction = CGPoint(x: 0, y: -1)
        default: return nil
        }
        self.fade = fade
    }

    package func offset(distance: CGFloat?, size: CGSize, flipped: Bool) -> CGPoint {
        let along = direction.x != 0 ? size.width : size.height
        let length = min(100_000, max(0, distance ?? along))
        return CGPoint(x: direction.x * length, y: direction.y * length * (flipped ? 1 : -1))
    }
}

public struct LoomHostedMotion: Equatable {
    package enum Pace: Equatable {
        case timing(LoomTiming), gentleSpring, bouncySpring

        package func curve(over duration: Double) -> LoomCurve {
            switch self {
            case let .timing(timing): return .timed(timing, duration: duration, delay: 0)
            case .gentleSpring: return LoomEntranceTrack.Motion.spring(.soft, seconds: max(0.001, duration)).curve(side: .named("linear"))
            case .bouncySpring: return LoomEntranceTrack.Motion.spring(.stiff, seconds: max(0.001, duration)).curve(side: .named("linear"))
            }
        }
    }

    package struct Slide: Equatable {
        package let offset: CGPoint
        package let pace: Pace
    }

    public struct Scale: Equatable {
        public let factor: CGFloat
        package let pace: Pace
        package let aroundPivot: Bool
    }

    public struct Fade: Equatable {
        public let duration: Double
        public let timing: LoomTiming
    }

    package let duration: Double
    package let slide: Slide?
    public let scale: Scale?
    public let fade: Fade?

    package static let softFade = Fade(duration: 0.2, timing: .named("easeOut"))

    package init?(entering side: LoomTransition.Side, of owner: Element, size: CGSize, flipped: Bool) {
        guard LoomSlide(side.name) != nil || ["nativeSoftGrow", "grow", "springGrow", "fade", "opacity"].contains(side.name) else { return nil }
        self.init(side, of: owner, size: size, flipped: flipped, isEntering: true)
    }

    public init(leaving side: LoomTransition.Side, of owner: Element, size: CGSize, flipped: Bool) {
        self.init(side, of: owner, size: size, flipped: flipped, isEntering: false)
    }

    private init(_ side: LoomTransition.Side, of owner: Element, size: CGSize, flipped: Bool, isEntering: Bool) {
        let motion = LoomSideMotion(side, animation: owner.style.animation, curve: owner.style.animationCurve)
        duration = motion.duration
        if let slide = LoomSlide(side.name) {
            (self.slide, fade) = Self.sliding(slide, side, motion, size: size, flipped: flipped)
            scale = nil
            return
        }
        slide = nil
        switch side.name {
        case isEntering ? "nativeSoftGrow" : "nativeSoftShrink":
            scale = Scale(factor: side.scale ?? 0.1, pace: .gentleSpring, aroundPivot: false)
            fade = Self.softFade
            return
        case isEntering ? "grow" : "shrink": scale = Scale(factor: side.scale ?? 0.2, pace: .timing(motion.timing), aroundPivot: false)
        case isEntering ? "springGrow" : "springShrink": scale = Scale(factor: side.scale ?? 0.2, pace: .bouncySpring, aroundPivot: isEntering)
        default: scale = nil
        }
        fade = Fade(duration: motion.duration, timing: motion.timing)
    }

    private static func sliding(_ slide: LoomSlide, _ side: LoomTransition.Side, _ motion: LoomSideMotion, size: CGSize, flipped: Bool) -> (Slide, Fade?) {
        let springs = side.curve == .spring
        let step = Slide(offset: slide.offset(distance: side.scale, size: size, flipped: flipped), pace: springs ? .gentleSpring : .timing(motion.timing))
        return (step, slide.fade ? Fade(duration: motion.duration, timing: springs ? .named("easeOut") : motion.timing) : nil)
    }

    package static func center(of size: CGSize, anchor: CGPoint, pivot: CGPoint? = nil) -> CGPoint {
        let pivot = pivot ?? CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        return CGPoint(x: pivot.x - size.width * anchor.x, y: pivot.y - size.height * anchor.y)
    }

    package static func owner(of element: Element) -> Element? {
        element.nearest { $0.style.transition.contains("|") }
    }

    package static func moveCurve(of owner: Element) -> LoomCurve? {
        let duration = owner.style.animation
        guard duration > 0 else { return nil }
        return owner.style.animationCurve ?? LoomCurve(kind: .timing("easeInOut"), duration: duration, delay: 0)
    }
}

package struct LoomNativeMotion {
    package static let appearKey = "loom.appear", appearOpacityKey = "loom.appearOpacity"
    package static let retireKey = "loom.retire", retireScaleKey = "loom.retireScale", retireSlideKey = "loom.retireSlide"
    package static let exitKeys = [retireKey, retireScaleKey, retireSlideKey]

    package let enter: LoomTransition.Side
    package let exit: LoomTransition.Side?
    package let owner: Element
    private let longest: Double

    private init(_ owner: Element, longest: Double) {
        (self.owner, self.longest) = (owner, longest)
        let transition = LoomTransition(owner.style.transition)
        enter = transition.enter
        exit = transition.exit
    }

    package static func owner(_ e: Element, longest: Double = .infinity) -> LoomNativeMotion? { LoomHostedMotion.owner(of: e).map { LoomNativeMotion($0, longest: longest) } }

    package func bounded(_ duration: Double) -> Double { min(longest, max(0, duration)) }

    package var duration: Double { bounded(LoomSideMotion.duration(owner.style.animation)) }

    package var timing: LoomTiming { LoomSideMotion.timing(ofView: owner.style.animationCurve) }

    package var curve: LoomCurve? { LoomHostedMotion.moveCurve(of: owner)?.bounded(longest) }

    package static func scaledTransform(_ factor: CGFloat, size: CGSize, anchor: CGPoint, pivot: CGPoint? = nil) -> LoomTransform3D {
        let c = LoomHostedMotion.center(of: size, anchor: anchor, pivot: pivot), scale = min(100, max(0, factor))
        return LoomTransform3D.identity.translatedBy(x: c.x, y: c.y, z: 0).scaledBy(x: scale, y: scale, z: 1).translatedBy(x: -c.x, y: -c.y, z: 0)
    }

    package func entering(size: CGSize, flipped: Bool) -> (slide: (CGPoint, LoomCurve)?, scale: (LoomHostedMotion.Scale, LoomCurve)?, fade: LoomCurve?)? {
        guard let motion = LoomHostedMotion(entering: enter, of: owner, size: size, flipped: flipped) else { return nil }
        let duration = bounded(motion.duration)
        return (motion.slide.map { ($0.offset, $0.pace.curve(over: duration)) },
                motion.scale.map { ($0, $0.pace.curve(over: duration)) },
                motion.fade.map { .timed($0.timing, duration: bounded($0.duration), delay: 0) })
    }

    package func leaving(size: CGSize, flipped: Bool) -> (total: Double, slide: (CGPoint, LoomCurve)?, fade: LoomCurve?, scale: (CGFloat, LoomCurve)?)? {
        guard let exit else { return nil }
        let motion = LoomHostedMotion(leaving: exit, of: owner, size: size, flipped: flipped)
        let duration = bounded(motion.duration), fading = bounded(motion.fade?.duration ?? 0)
        return (max(duration, fading),
                motion.slide.map { ($0.offset, $0.pace.curve(over: duration)) },
                motion.fade.map { .timed($0.timing, duration: fading, delay: 0) },
                motion.scale.map { ($0.factor, $0.pace.curve(over: duration)) })
    }
}

extension LoomCurve {
    package func bounded(_ longest: Double) -> LoomCurve { LoomCurve(kind: kind, duration: min(longest, duration), delay: min(longest, delay)) }
}
