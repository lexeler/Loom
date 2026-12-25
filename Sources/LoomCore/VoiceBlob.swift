import Foundation
import LoomCoreAnimation

public struct LoomVoiceBlobRandom {
    private var state: UInt64

    public init(seed: UInt64 = .random(in: 1 ... .max)) { state = seed | 1 }

    mutating func next(_ n: UInt32) -> UInt32 {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return UInt32(truncatingIfNeeded: (state &* 2685821657736338717) >> 32) % n
    }
}

public struct LoomVoiceBlobConfig: Equatable {
    public let minScale, maxScale, minSpeed, maxSpeed, minRandomness, maxRandomness: CGFloat
    public let isCircle: Bool
    public let opacity: CGFloat

    static func circle(_ range: (CGFloat, CGFloat)) -> LoomVoiceBlobConfig {
        LoomVoiceBlobConfig(minScale: range.0, maxScale: range.1, minSpeed: 0.2, maxSpeed: 0.6, minRandomness: 0.1, maxRandomness: 0.5, isCircle: true, opacity: 1)
    }

    static func wave(_ range: (CGFloat, CGFloat), opacity: CGFloat) -> LoomVoiceBlobConfig {
        LoomVoiceBlobConfig(minScale: range.0, maxScale: range.1, minSpeed: 1.5, maxSpeed: 7, minRandomness: 1, maxRandomness: 1, isCircle: false, opacity: opacity)
    }

    public static func backToFront(_ blobs: Value) -> [LoomVoiceBlobConfig] {
        var ranges: [(CGFloat, CGFloat)] = [(0, 0), (0.7, 0.8), (0.8, 0.9)]
        if let list = blobs.asList, list.count == 3 {
            ranges = zip(list, ranges).map { item, fallback in
                let pair = item.asList ?? []
                let low = pair.first?.asDouble.map { CGFloat($0) }
                let high = pair.dropFirst().first?.asDouble.map { CGFloat($0) }
                return (low ?? fallback.0, high ?? low ?? fallback.1)
            }
        }
        return [.wave(ranges[2], opacity: 0.15), .wave(ranges[1], opacity: 0.3), .circle(ranges[0])]
    }

    public var isVisible: Bool { maxScale > 0 || minScale > 0 }

    public func scale(_ level: CGFloat) -> CGFloat { minScale + (maxScale - minScale) * level }
}

public struct LoomVoiceBlobOutline: Equatable {
    public struct Curve: Equatable {
        public let control1, control2, end: CGPoint
    }

    public let start: CGPoint
    public let curves: [Curve]
}

public enum LoomVoiceBlobGeometry {
    static let pointsCount = 8
    static let smoothness: CGFloat = {
        let angle = (CGFloat.pi * 2) / CGFloat(pointsCount)
        return ((4 / 3) * tan(angle / 4)) / sin(angle / 2) / 2
    }()

    static func points(randomness: CGFloat, size: CGSize, random: inout LoomVoiceBlobRandom) -> [CGPoint] {
        let angle = (CGFloat.pi * 2) / CGFloat(pointsCount)
        let rangeStart: CGFloat = 1 / (1 + randomness / 10)
        let startAngle = angle * CGFloat(random.next(100)) / 100
        return (0 ..< pointsCount).map { i in
            let offset = (rangeStart + CGFloat(random.next(1000)) / 1000 * (1 - rangeStart)) / 2
            let angleRandomness: CGFloat = angle * 0.1
            let randAngle = angle + angle * ((angleRandomness * CGFloat(random.next(100)) / 100) - angleRandomness * 0.5)
            let x = sin(startAngle + CGFloat(i) * randAngle)
            let y = cos(startAngle + CGFloat(i) * randAngle)
            return CGPoint(x: x * offset * size.width, y: y * offset * size.height)
        }
    }

    private static func mix(_ p: CGPoint, _ q: CGPoint, _ t: CGFloat) -> CGPoint {
        CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t)
    }

    public static func lerp(_ a: [CGPoint], _ b: [CGPoint], _ t: CGFloat) -> [CGPoint] {
        (0..<min(a.count, b.count)).map { mix(a[$0], b[$0], t) }
    }

    public static func outline(_ points: [CGPoint]) -> LoomVoiceBlobOutline {
        outline(count: points.count) { points[$0] }
    }

    package static func outline(from: [CGPoint], to: [CGPoint], at t: CGFloat) -> LoomVoiceBlobOutline {
        outline(count: min(from.count, to.count)) { mix(from[$0], to[$0], t) }
    }

    private static func outline(count: Int, point: (Int) -> CGPoint) -> LoomVoiceBlobOutline {
        guard count > 0 else { return LoomVoiceBlobOutline(start: .zero, curves: []) }
        let first = point(0), last = point(count - 1)
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)) }
        func controls(_ prev: CGPoint, _ curr: CGPoint, _ next: CGPoint, _ inLength: CGFloat, _ outLength: CGFloat) -> (inC: CGPoint, outC: CGPoint) {
            let raw = atan2(-next.y + prev.y, next.x - prev.x)
            let angle = raw < 0 ? abs(raw) : 2 * .pi - raw
            let inAngle = angle + .pi
            return (CGPoint(x: curr.x + inLength * cos(inAngle), y: curr.y + inLength * sin(inAngle)), CGPoint(x: curr.x + outLength * cos(angle), y: curr.y + outLength * sin(angle)))
        }
        let closing = smoothness * distance(last, first)
        var previous = first, current = count > 1 ? point(1) : first
        var length = smoothness * distance(first, current)
        let start = controls(last, first, current, closing, length)
        var outgoing = start.outC
        var curves: [LoomVoiceBlobOutline.Curve] = []
        curves.reserveCapacity(count)
        for i in 1..<count {
            let next = i + 1 < count ? point(i + 1) : first
            let nextLength = i + 1 < count ? smoothness * distance(current, next) : closing
            let pair = controls(previous, current, next, length, nextLength)
            curves.append(.init(control1: outgoing, control2: pair.inC, end: current))
            (previous, current) = (current, next)
            outgoing = pair.outC
            length = nextLength
        }
        curves.append(.init(control1: outgoing, control2: start.inC, end: first))
        return LoomVoiceBlobOutline(start: first, curves: curves)
    }

    static func easeOut(_ x: Double) -> Double {
        let p1x = 0.0, p2x = 0.58
        let cx = 3 * p1x, bx = 3 * (p2x - p1x) - cx, ax = 1 - cx - bx
        let cy = 0.0, by = 3.0 - cy, ay = 1 - cy - by
        func sx(_ t: Double) -> Double { ((ax * t + bx) * t + cx) * t }
        func dx(_ t: Double) -> Double { (3 * ax * t + 2 * bx) * t + cx }
        var t = x
        for _ in 0 ..< 8 {
            let e = sx(t) - x
            if abs(e) < 1e-7 { break }
            let d = dx(t)
            if abs(d) < 1e-6 { break }
            t -= e / d
        }
        if abs(sx(t) - x) > 1e-5 {
            var lo = 0.0, hi = 1.0
            t = x
            for _ in 0 ..< 40 {
                let v = sx(t)
                if abs(v - x) < 1e-7 { break }
                if v < x { lo = t } else { hi = t }
                t = (lo + hi) / 2
            }
        }
        return ((ay * t + by) * t + cy) * t
    }
}

public struct LoomVoiceBlobMorph {
    public let config: LoomVoiceBlobConfig
    public var size: CGSize = .zero
    public private(set) var from: [CGPoint]?
    public private(set) var to: [CGPoint]?
    public private(set) var cycle: (begin: Double, duration: Double)?
    private var speedLevel: CGFloat = 0

    public init(_ config: LoomVoiceBlobConfig) { self.config = config }

    public mutating func hear(_ level: CGFloat) { speedLevel = max(speedLevel, level) }

    private func progress(at now: Double) -> CGFloat? {
        guard let cycle else { return nil }
        let t = max(0, min(1, (now - cycle.begin) / cycle.duration))
        return CGFloat(LoomVoiceBlobGeometry.easeOut(t))
    }

    public func points(at now: Double) -> [CGPoint]? {
        guard let from, let to, let t = progress(at: now) else { return from }
        return LoomVoiceBlobGeometry.lerp(from, to, t)
    }

    func outline(at now: Double) -> LoomVoiceBlobOutline? {
        guard let from else { return nil }
        guard let to, let t = progress(at: now) else { return LoomVoiceBlobGeometry.outline(from) }
        return LoomVoiceBlobGeometry.outline(from: from, to: to, at: t)
    }

    public mutating func start(at now: Double, random: inout LoomVoiceBlobRandom) -> Bool {
        guard !config.isCircle, config.isVisible, size != .zero else { return false }
        if cycle != nil { from = points(at: now) }
        next(begin: now, random: &random)
        return true
    }

    public mutating func stop(at now: Double) {
        from = points(at: now)
        to = nil
        cycle = nil
    }

    public mutating func finishCycle(resumingAt now: Double? = nil, random: inout LoomVoiceBlobRandom) -> Bool {
        guard let cycle else { return false }
        from = to
        next(begin: now ?? cycle.begin + cycle.duration, random: &random)
        return true
    }

    private mutating func next(begin: Double, random: inout LoomVoiceBlobRandom) {
        let randomness = config.minRandomness + (config.maxRandomness - config.minRandomness) * speedLevel
        if from == nil { from = LoomVoiceBlobGeometry.points(randomness: randomness, size: size, random: &random) }
        to = LoomVoiceBlobGeometry.points(randomness: randomness, size: size, random: &random)
        cycle = (begin, Double(1 / (config.minSpeed + (config.maxSpeed - config.minSpeed) * speedLevel)))
        speedLevel = 0
    }
}

public struct LoomVoiceBlobLevel {
    public static let decay: CGFloat = 0.9

    public var value: CGFloat
    public var target: CGFloat
    public var since: Double

    public init(_ value: CGFloat = 0, to target: CGFloat = 0, since: Double = 0) {
        self.value = value
        self.target = target
        self.since = since
    }

    public static func normalized(_ level: Double, max limit: Double) -> CGFloat {
        min(1, max(CGFloat(level) / (limit > 0 ? CGFloat(limit) : 1), 0))
    }

    public func current(at now: Double) -> CGFloat {
        let k = pow(Self.decay, CGFloat(max(0, now - since) * 60))
        return value * k + target * (1 - k)
    }

    public var settling: Double? {
        let delta = abs(target - value)
        return delta > 0.0005 ? Double(log(0.001 / delta) / (60 * log(Self.decay))) : nil
    }
}

public struct LoomVoiceBlobSpring {
    public static let appear = LoomVoiceBlobSpring(mass: 5, stiffness: 900, damping: 88, duration: nil, from: 0.1, to: 1)
    public static let disappear = LoomVoiceBlobSpring(mass: 3, stiffness: 1000, damping: 500, duration: 0.5, from: 1, to: 0.1)
    public static let playback = 0.6

    public let mass, stiffness, damping: Double
    public let duration: Double?
    public let from, to: CGFloat

    func scale(at elapsed: Double) -> CGFloat {
        let timing = LoomAnimationTiming(kind: .spring(mass: mass, stiffness: stiffness, damping: damping,
                                                       springDuration: duration ?? LoomAnimationTiming.settling(mass: mass, stiffness: stiffness, damping: damping)),
                                         duration: Self.playback, delay: 0)
        return from + (to - from) * CGFloat(timing.progress(at: elapsed))
    }
}

public struct LoomVoiceBlobModel {
    public struct Shape {
        public let outline: LoomVoiceBlobOutline?
        public let scale: CGFloat
        public let opacity: CGFloat
    }

    private var blobs: [LoomVoiceBlobMorph] = []
    private var ranges: Value = .null
    private var size: CGSize = .zero
    private var active = false
    private var still = false
    private var audioLevel: CGFloat = 0
    private var level = LoomVoiceBlobLevel()
    private var spring: (curve: LoomVoiceBlobSpring, begin: Double)?
    private var random: LoomVoiceBlobRandom

    public init(random: LoomVoiceBlobRandom = LoomVoiceBlobRandom()) { self.random = random }

    public mutating func update(level raw: Double, max limit: Double, animated: Bool, ranges: Value, size: CGSize, reduceMotion: Bool, at now: Double) {
        if blobs.isEmpty || ranges != self.ranges {
            self = LoomVoiceBlobModel(random: random)
            self.ranges = ranges
            blobs = LoomVoiceBlobConfig.backToFront(ranges).map(LoomVoiceBlobMorph.init)
        }
        let resized = size != self.size
        if resized {
            self.size = size
            for i in blobs.indices { blobs[i].size = size }
        }
        let normalized = LoomVoiceBlobLevel.normalized(raw, max: limit)
        if normalized != audioLevel {
            audioLevel = normalized
            for i in blobs.indices { blobs[i].hear(audioLevel) }
            if active { level = LoomVoiceBlobLevel(level.current(at: now), to: audioLevel, since: now) }
        }
        still = reduceMotion
        let moves = animated && !reduceMotion
        if moves != active {
            moves ? start(now) : stop(now)
        } else if active && resized {
            startMorphs(now)
        }
        if still { rest(shown: animated, resized: resized, now) }
        for i in blobs.indices {
            while let cycle = blobs[i].cycle, now >= cycle.begin + cycle.duration {
                let late = now - cycle.begin - cycle.duration > cycle.duration
                _ = blobs[i].finishCycle(resumingAt: late ? now : nil, random: &random)
            }
        }
    }

    private func isSettling(at now: Double) -> Bool {
        guard active, let duration = level.settling else { return false }
        return now < level.since + duration
    }

    public func shapes(at now: Double) -> [Shape] {
        let loudness = still ? 0 : level.current(at: now)
        let spread = spring.map { $0.curve.scale(at: now - $0.begin) } ?? 1
        var shapes: [Shape] = []
        shapes.reserveCapacity(blobs.count)
        for blob in blobs where blob.config.isVisible {
            let scale = blob.config.scale(loudness)
            if blob.config.isCircle {
                shapes.append(Shape(outline: nil, scale: scale, opacity: blob.config.opacity))
            } else if scale > 0, still || blob.config.scale(level.target) > 0 || isSettling(at: now),
                      let outline = blob.outline(at: now) {
                shapes.append(Shape(outline: outline, scale: scale * spread, opacity: blob.config.opacity))
            }
        }
        return shapes
    }

    public func isMoving(at now: Double) -> Bool {
        guard !still else { return false }
        let bouncing = spring.map { now < $0.begin + LoomVoiceBlobSpring.playback } ?? false
        for blob in blobs {
            let config = blob.config
            if (blob.cycle != nil || (bouncing && blob.from != nil)) && config.scale(level.target) > 0 { return true }
            if config.minScale != config.maxScale, config.isVisible, isSettling(at: now) { return true }
        }
        return false
    }

    private mutating func startMorphs(_ now: Double) {
        for i in blobs.indices { _ = blobs[i].start(at: now, random: &random) }
    }

    private mutating func start(_ now: Double) {
        active = true
        spring = (.appear, now)
        level = LoomVoiceBlobLevel(level.value, to: audioLevel, since: now)
        startMorphs(now)
    }

    private mutating func stop(_ now: Double) {
        active = false
        spring = (.disappear, now)
        level = LoomVoiceBlobLevel(level.current(at: now), to: level.current(at: now), since: now)
        for i in blobs.indices { blobs[i].stop(at: now) }
    }

    private mutating func rest(shown: Bool, resized: Bool, _ now: Double) {
        spring = shown ? nil : (.disappear, -.infinity)
        for i in blobs.indices where shown && (resized || blobs[i].from == nil) {
            blobs[i] = LoomVoiceBlobMorph(blobs[i].config)
            blobs[i].size = size
            if blobs[i].start(at: now, random: &random) { blobs[i].stop(at: .infinity) }
        }
    }
}
