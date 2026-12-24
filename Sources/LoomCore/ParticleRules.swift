import Foundation

public enum LoomParticles {
    private static let mostKeyframes = 64
    private static let shortestLife = 0.01

    public static func field(_ value: Value, _ name: String) -> Value? {
        guard case let .record(fields) = value else { return nil }
        return fields[name]
    }

    fileprivate static func number(_ value: Value, _ name: String) -> Double? { field(value, name)?.asCoordinate.map { Double($0) } }

    public static func usesSpriteKit(_ e: Element) -> Bool {
        e.kind == .particles && (e.style.image.hasSuffix(".sks") || field(e.style.particles, "engine")?.text == "spritekit")
    }

    public static func isPlaying(_ value: Value) -> Bool { field(value, "playing")?.isTruthy ?? true }

    public static func duration(_ value: Value) -> Double? { field(value, "duration")?.asFiniteDouble.flatMap { $0 > 0 ? $0 : nil } }

    public struct Area: Equatable {
        public let center: CGPoint
        public let size: CGSize

        package init(center: CGPoint, size: CGSize) {
            self.center = center
            self.size = size
        }

        public func circle(angle: CGFloat, fraction: CGFloat) -> CGPoint {
            let radius = size.width / 2 * fraction
            return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        }
    }

    public static func area(_ value: Value, in size: CGSize) -> Area {
        func part(_ name: String, _ fallback: Double) -> CGFloat { CGFloat(number(value, name) ?? fallback) }
        return Area(center: CGPoint(x: size.width * part("x", 0.5), y: size.height * part("y", 0.5)),
                    size: CGSize(width: size.width * part("width", 1), height: size.height * part("height", 1)))
    }

    public static func unplaced(_ value: Value) -> Value {
        guard case var .record(fields) = value else { return value }
        for placement in ["playing", "x", "y", "width", "height"] { fields[placement] = nil }
        return .record(fields)
    }

    public static func cells(_ value: Value) -> [Value] {
        guard case let .list(cells)? = field(value, "cells"), !cells.isEmpty else { return [value] }
        return cells
    }

    public static func rateScale<T: BinaryFloatingPoint>(_ cells: [LoomParticleCell], limit: T, span: (LoomParticleCell) -> Double) -> T {
        let live = cells.reduce(T.zero) { $0 + T($1.birthRate) * max(T(span($1)), T(shortestLife)) }
        return live > limit ? limit / live : 1
    }

    public static func keyframes(_ value: Value, color: (ColorRef?) -> (red: Double, green: Double, blue: Double, alpha: Double)) -> [LoomParticleColorKeyframe] {
        guard case let .list(items)? = field(value, "colors"), !items.isEmpty, items.count <= mostKeyframes else { return [] }
        var frames = zip(items, times(value, count: items.count)).map { item, time in
            let c = color(ColorRef(item))
            return LoomParticleColorKeyframe(time: time, red: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
        }
        let shown = frames.indices.filter { frames[$0].alpha > 0 }
        for i in frames.indices where frames[i].alpha == 0 {
            guard let near = shown.min(by: { abs($0 - i) < abs($1 - i) }) else { break }
            frames[i].red = frames[near].red
            frames[i].green = frames[near].green
            frames[i].blue = frames[near].blue
        }
        return frames
    }

    private static func times(_ value: Value, count: Int) -> [Double] {
        guard case let .list(given)? = field(value, "times"), given.count == count else {
            return (0..<count).map { count == 1 ? 0 : Double($0) / Double(count - 1) }
        }
        var latest = 0.0
        return given.map {
            latest = max(latest, min(Double($0.asCoordinate ?? 0), 1))
            return latest
        }
    }

    package static func fade(_ frames: [LoomParticleColorKeyframe], lifetime: Double) -> (start: LoomParticleColorKeyframe, speed: LoomParticleColorKeyframe?)? {
        guard let last = frames.last, let peak = frames.indices.max(by: { frames[$0].alpha < frames[$1].alpha }) else { return nil }
        let start = peak < frames.count - 1 ? frames[peak] : frames[0]
        let span = Float(max(last.time - start.time, 0)) * max(Float(lifetime), Float(shortestLife))
        guard span > 0 else { return (start, nil) }
        func speed(_ delta: Double) -> Double { Double(Float(delta) / span) }
        return (start, LoomParticleColorKeyframe(time: Double(span), red: speed(last.red - start.red), green: speed(last.green - start.green),
                                                 blue: speed(last.blue - start.blue), alpha: speed(last.alpha - start.alpha)))
    }
}

public struct LoomParticleColorKeyframe: Equatable {
    public var time: Double
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(time: Double, red: Double, green: Double, blue: Double, alpha: Double) {
        self.time = time
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

public struct LoomParticleCell: Equatable {
    public var birthRate: Double
    public var lifetime: Double
    public var lifetimeRange: Double
    public let velocity: Double
    public let velocityRange: Double
    public let direction: Double
    public let emissionRange: Double
    public let spin: Double
    public let spinRange: Double
    public let scale: Double
    public let scaleRange: Double
    public let scaleSpeed: Double
    public let alphaSpeed: Double
    public let alphaRange: Double
    public let colorRange: Double
    public let xAcceleration: Double
    public let yAcceleration: Double
    public let size: Double
    public let image: String

    public init(_ value: Value, defaults: Value = .null, image: String) {
        func number(_ name: String, _ fallback: Double) -> Double { LoomParticles.number(value, name) ?? LoomParticles.number(defaults, name) ?? fallback }
        func radians(_ name: String, _ fallback: Double) -> Double { number(name, fallback) * .pi / 180 }
        birthRate = number("birthRate", 10)
        lifetime = number("lifetime", 2)
        lifetimeRange = number("lifetimeRange", 0)
        velocity = number("velocity", 40)
        velocityRange = number("velocityRange", 0)
        direction = radians("direction", -90)
        emissionRange = radians("emissionRange", 0)
        spin = radians("spin", 0)
        spinRange = radians("spinRange", 0)
        scale = number("scale", 1)
        scaleRange = number("scaleRange", 0)
        scaleSpeed = number("scaleSpeed", 0)
        alphaSpeed = number("alphaSpeed", 0)
        alphaRange = number("alphaRange", 0)
        colorRange = number("colorRange", 0)
        xAcceleration = number("xAcceleration", 0)
        yAcceleration = number("yAcceleration", 0)
        size = number("size", 8)
        self.image = (LoomParticles.field(value, "image") ?? LoomParticles.field(defaults, "image"))?.text ?? image
    }

    public static func color(_ value: Value, defaults: Value = .null) -> ColorRef? {
        (LoomParticles.field(value, "color") ?? LoomParticles.field(defaults, "color")).flatMap { ColorRef($0) }
    }

    package mutating func boundLife(to longest: Double) {
        let life = min(max(Float(lifetime), 0), Float(longest))
        lifetime = Double(life)
        lifetimeRange = Double(min(max(Float(lifetimeRange), 0), Float(longest) - life))
    }
}
