import Foundation

public struct LoomEntranceTrack: Equatable {
    public enum Property: String {
        case opacity
        case scale = "transform.scale"
        case x = "transform.translation.x"
        case y = "transform.translation.y"
        case blur = "filters.gaussianBlur.inputRadius"
    }

    public enum Easing {
        case plain, out, side
    }

    public enum Motion: Equatable {
        case spring(Spring, seconds: Double?)
        case timed(Double, Easing)
        case curve(LoomCurve)

        public func curve(side: LoomTiming) -> LoomCurve {
            switch self {
            case let .curve(own):
                return own
            case let .timed(seconds, easing):
                switch easing {
                case .plain: return .timed(.named("linear"), duration: seconds, delay: 0)
                case .out: return .timed(.named("easeOut"), duration: seconds, delay: 0)
                case .side: return .timed(side, duration: seconds, delay: 0)
                }
            case let .spring(spring, seconds):
                let length = spring.length ?? spring.settling
                return LoomCurve(kind: .spring(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping, springDuration: length), duration: seconds ?? length, delay: 0)
            }
        }

        package static func side(_ side: LoomTransition.Side, seconds: Double) -> Motion {
            side.curve == .spring ? .spring(.soft, seconds: max(0.001, seconds)) : .timed(seconds, .side)
        }
    }

    public struct Spring: Equatable {
        public let mass: CGFloat
        public let stiffness: CGFloat
        public let damping: CGFloat
        public var length: Double?

        public static let soft = Spring(mass: 3, stiffness: 1000, damping: 500, length: 0.5)
        public static let stiff = Spring(mass: 5, stiffness: 900, damping: 88)
        public static let loose = Spring(mass: 1, stiffness: 100, damping: 14)

        var settling: Double { LoomSpringCurve.settling(mass: mass, stiffness: stiffness, damping: damping) }
    }

    public let property: Property
    public let from: CGFloat
    public var to: CGFloat?
    public let motion: Motion
    public var holds = false

    public static func tracks(_ side: LoomTransition.Side, duration: Double, curve: LoomCurve?, animation: Double, scale: @autoclosure () -> CGFloat = 1,
                              outside: @autoclosure () -> CGFloat) -> [LoomEntranceTrack] {
        func fade(_ motion: Motion, to: CGFloat? = nil) -> LoomEntranceTrack {
            LoomEntranceTrack(property: .opacity, from: 0, to: to, motion: motion)
        }
        func grow(from: CGFloat, _ motion: Motion, holds: Bool = false) -> LoomEntranceTrack {
            let own = scale()
            return LoomEntranceTrack(property: .scale, from: from * own, to: own, motion: motion, holds: holds)
        }
        if let slide = LoomSlide(side.name) { return slide.fade ? [fade(slide.fading(side, seconds: duration))] : [] }
        switch side.name {
        case "softGrow", "softGrowHold", "nativeSoftGrow":
            return [grow(from: side.scale ?? 0.1, .spring(.soft, seconds: duration), holds: side.name == "softGrowHold"), fade(.timed(0.2, .out), to: 1)]
        case "grow":
            return [grow(from: side.scale ?? 0.2, .timed(duration, .side)), fade(.timed(duration, .side))]
        case "springGrow":
            return [grow(from: side.scale ?? 0.2, .spring(.stiff, seconds: duration)), fade(.timed(duration, .side))]
        case "fade", "opacity":
            if side.curve == .spring { return [fade(.spring(.soft, seconds: max(0.001, duration)))] }
            if side.curve != nil || side.duration != nil { return [fade(.timed(duration, .side))] }
            return [fade(curve.map(Motion.curve) ?? .timed(max(0.2, animation), .plain))]
        case "scale", "pop":
            return [grow(from: 0.6, .spring(.loose, seconds: nil)), fade(.timed(0.2, .plain))]
        case "bounce":
            return [grow(from: side.scale ?? 0.1, .spring(.stiff, seconds: 0.3)), fade(.timed(0.2, .out))]
        case "slideLeading":
            return [LoomEntranceTrack(property: .x, from: outside(), motion: .timed(0.2, .out)), fade(.timed(0.2, .out))]
        case "slide":
            return [LoomEntranceTrack(property: .y, from: 12, motion: .timed(0.25, .out)), fade(.timed(0.25, .plain))]
        default:
            return animation > 0 ? [fade(.timed(animation, .out))] : []
        }
    }

    public static func leaving(_ side: LoomTransition.Side, duration: Double, opacity: CGFloat = 1, scale: CGFloat = 1, own: CGFloat = 1) -> [LoomEntranceTrack] {
        func fade(_ motion: Motion) -> LoomEntranceTrack { LoomEntranceTrack(property: .opacity, from: opacity, to: 0, motion: motion) }
        func shrink(to factor: CGFloat, _ motion: Motion) -> LoomEntranceTrack {
            LoomEntranceTrack(property: .scale, from: scale, to: (side.scale ?? factor) * own, motion: motion, holds: true)
        }
        if let slide = LoomSlide(side.name) { return slide.fade ? [fade(slide.fading(side, seconds: duration))] : [] }
        switch side.name {
        case "softShrink", "nativeSoftShrink":
            return [fade(.timed(0.2, .out)), shrink(to: 0.1, .spring(.soft, seconds: max(0.001, duration)))]
        case "softGrow", "softGrowHold", "nativeSoftGrow":
            return [fade(.timed(0.2, .out))]
        case "shrink":
            return [fade(.side(side, seconds: duration)), shrink(to: 0.2, .timed(duration, .side))]
        case "springShrink":
            return [fade(.side(side, seconds: duration)), shrink(to: 0.2, .spring(.stiff, seconds: max(0.001, duration)))]
        default:
            return [fade(.side(side, seconds: duration))]
        }
    }

    public static func enteringBlur(_ side: LoomTransition.Side, duration: Double, limit: CGFloat, own: @autoclosure () -> CGFloat = 0) -> LoomEntranceTrack? {
        blur(side, duration: duration, limit: limit).map { LoomEntranceTrack(property: .blur, from: $0.radius, to: own(), motion: $0.motion) }
    }

    public static func leavingBlur(_ side: LoomTransition.Side, duration: Double, limit: CGFloat, shown: @autoclosure () -> CGFloat = 0) -> LoomEntranceTrack? {
        guard LoomSlide(side.name) == nil else { return nil }
        return blur(side, duration: duration, limit: limit).map { LoomEntranceTrack(property: .blur, from: shown(), to: $0.radius, motion: $0.motion, holds: true) }
    }

    private static func blur(_ side: LoomTransition.Side, duration: Double, limit: CGFloat) -> (radius: CGFloat, motion: Motion)? {
        guard let radius = side.blurRadius, radius > 0 else { return nil }
        return (min(limit, radius), side.blurDuration.map { .timed($0, .out) } ?? .timed(duration, .side))
    }

    public static func outside(_ frame: CGRect, containerWidth: CGFloat?, mirrored: Bool) -> CGFloat {
        mirrored ? (containerWidth ?? frame.maxX) - frame.minX : -frame.maxX
    }
}

public struct LoomSideShift: Equatable {
    public let offset: CGPoint
    public let motion: LoomEntranceTrack.Motion

    public static func entering(_ side: LoomTransition.Side, size: CGSize, duration: Double, curve: LoomCurve?) -> [LoomSideShift] {
        var shifts: [LoomSideShift] = []
        if let slide = slide(side, size: size, duration: duration) { shifts.append(slide) }
        if let offset = side.offset, offset != .zero {
            let own = side.duration == nil && side.curve != .spring ? curve : nil
            shifts.append(LoomSideShift(offset: offset, motion: own.map { .curve($0) } ?? .side(side, seconds: duration)))
        }
        return shifts
    }

    public static func leaving(_ side: LoomTransition.Side, size: CGSize, duration: Double) -> LoomSideShift? {
        if let slide = slide(side, size: size, duration: duration) { return slide }
        guard let offset = side.offset, offset != .zero else { return nil }
        return LoomSideShift(offset: offset, motion: .timed(duration, .side))
    }

    private static func slide(_ side: LoomTransition.Side, size: CGSize, duration: Double) -> LoomSideShift? {
        LoomSlide(side.name).map { LoomSideShift(offset: $0.offset(distance: side.scale, size: size, flipped: true), motion: .side(side, seconds: duration)) }
    }
}

private extension LoomSlide {
    func fading(_ side: LoomTransition.Side, seconds: Double) -> LoomEntranceTrack.Motion { .timed(seconds, side.curve == .spring ? .out : .side) }
}
