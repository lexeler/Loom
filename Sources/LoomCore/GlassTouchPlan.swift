import Foundation
import LoomGeometry

public enum LoomGlassPressAnswer {
    case glass(Element)
    case outside
    case nobody
}

public enum LoomGlassTouchPlan {
    public static func isInteractive(_ e: Element) -> Bool { isInteractive(e.style.backdrop) }

    package static func isInteractive(_ value: Value) -> Bool {
        guard case let .record(backdrop) = value, backdrop["material"]?.text == "glass" else { return false }
        return backdrop["interactive"]?.isTruthy == true
    }

    public static func target(_ e: Element) -> Element? {
        e.nearest(where: isInteractive) ?? ancestorPressed(e)
    }

    public static func answer(to e: Element) -> LoomGlassPressAnswer {
        guard !e.style.disabled else { return .nobody }
        guard let glass = target(e) else { return .outside }
        return glass.style.disabled ? .nobody : .glass(glass)
    }

    public static func ancestorPressed(_ e: Element) -> Element? {
        for child in e.children {
            if isInteractive(child), case let .record(backdrop) = child.style.backdrop, backdrop["ancestorPress"]?.isTruthy == true { return child }
            if child.kind.isTransparent, let found = ancestorPressed(child) { return found }
        }
        return nil
    }

    public static func delta(from start: CGPoint, to point: CGPoint, tracking: Bool) -> CGPoint {
        tracking ? CGPoint(x: point.x - start.x, y: point.y - start.y) : .zero
    }

    public static func stretch(size: CGSize, tracking: Bool, delta: CGPoint, lift: Double = 4) -> LoomGlassStretch {
        let width = max(1, Double(size.width)), height = max(1, Double(size.height))
        let aspect = width / height
        guard tracking else { return .identity }
        let base = 1 + lift / (width < height ? height : width)
        let x = Double(delta.x) / aspect
        let y = Double(delta.y)
        let length = (x * x + y * y).squareRoot()
        guard length != 0 else { return LoomGlassStretch(scaleX: base, scaleY: base, tx: 0, ty: 0) }
        let nx = x / length, ny = y / length
        let k = -1 / ((length / height) / (5 * aspect) + 1) + 1
        let extra = (height + 16 / aspect) / height - 1
        let t = extra * k * aspect
        let scaleX: Double
        let scaleY: Double
        if abs(nx) > abs(ny) {
            let d = abs(nx) - abs(ny)
            scaleX = base * (1 + t * d)
            scaleY = base * (1 / (1 + t * d))
        } else {
            let d = abs(ny) - abs(nx)
            scaleX = base * (1 / (1 + t * d))
            scaleY = base * (1 + t * d)
        }
        return LoomGlassStretch(scaleX: scaleX, scaleY: scaleY, tx: nx * 24 * k, ty: ny * 24 * k)
    }

    static let barLiftDuration = 0.45

    static func barLift(height: Double) -> Double { 16 - 12 * min(1, max(0, (height - 44) / 116)) }

    static func barStretch(size: CGSize, start: CGPoint, point: CGPoint) -> LoomGlassStretch {
        let width = max(1, Double(size.width)), height = max(1, Double(size.height))
        let limit = 6000 + 18000 * min(1, max(0, (min(width, height) - 44) / 116))
        let lift = 1 + barLift(height: height) / max(width, height)
        func pull(_ start: Double, _ point: Double, _ side: Double) -> Double {
            let inside = abs(min(side, max(0, point)) - start)
            return (inside / 4 + abs(point - start) - inside) / limit
        }
        let x = pull(Double(start.x), Double(point.x), width), y = pull(Double(start.y), Double(point.y), height)
        return LoomGlassStretch(scaleX: lift + x - y, scaleY: lift - x + y, tx: (point.x < start.x ? -x : x) * width, ty: (point.y < start.y ? -y : y) * height)
    }

    public static func glow(size: CGSize) -> MetalGlassPress {
        var glow = MetalGlassPress(width: Double(size.width), height: Double(size.height))
        glow.pressedScale = 1
        return glow
    }

    public static func barGlow(height: Double) -> MetalGlassPress {
        let p = min(1, max(0, (height - 44) / 116))
        var glow = MetalGlassPress(pressedScale: 1, glowLevel: 0.3 - 0.1 * p, bigGlowLevel: 1 - p)
        glow.glowBaseSize = 1.5 * height
        glow.glowIsWhite = true
        glow.dragGlowDistance = 50
        return glow
    }
}

public struct LoomGlassStretch: Equatable {
    public var scaleX: Double
    public var scaleY: Double
    public var tx: Double
    public var ty: Double

    public init(scaleX: Double, scaleY: Double, tx: Double, ty: Double) { (self.scaleX, self.scaleY, self.tx, self.ty) = (scaleX, scaleY, tx, ty) }

    public static let identity = LoomGlassStretch(scaleX: 1, scaleY: 1, tx: 0, ty: 0)

    public var transform: LoomTransform3D {
        var transform = LoomTransform3D.identity
        (transform.m11, transform.m22, transform.m41, transform.m42) = (CGFloat(scaleX), CGFloat(scaleY), CGFloat(tx), CGFloat(ty))
        return transform
    }
}

public struct LoomGlassPressSpringParameters: Equatable {
    public let mass: CGFloat
    public let stiffness: CGFloat
    public let damping: CGFloat

    public init(mass: CGFloat, stiffness: CGFloat, damping: CGFloat) { (self.mass, self.stiffness, self.damping) = (mass, stiffness, damping) }

    public static let liftOn = Self(mass: 1.36, stiffness: 568, damping: 39.7)
    public static let liftOff = Self(mass: 2, stiffness: 460, damping: 21.8)
    public static let barLiftOn = Self(mass: 1, stiffness: 411, damping: 25.5)
    public static let barLiftOff = Self(mass: 1, stiffness: 311.5, damping: 21.4)

    public var curve: LoomCurve {
        let mass = Double(mass), stiffness = Double(stiffness), damping = Double(damping)
        return LoomCurve(kind: .spring(mass: mass, stiffness: stiffness, damping: damping), duration: LoomCurve.settling(mass: mass, stiffness: stiffness, damping: damping), delay: 0)
    }
}
