import Foundation
import LoomCore
import LoomDeformables
import LoomSIMD
import LoomUI

final class P2Deformable {
    weak var element: Element?
    let shape = LoomDeformableShape()
    let spec: Value
    let size: CGSize
    let drag: Bool
    var layout: CGPoint
    var body: ParticleBody
    var sensors = ParticleSensorTracker()
    var displayedCenter: SIMD3<Float>
    var dirty = true

    init(element: Element, spec: Value, layout: CGPoint, body: ParticleBody, drag: Bool) {
        self.element = element
        self.spec = spec
        size = element.frame.size
        self.layout = layout
        self.body = body
        displayedCenter = body.center
        self.drag = drag
    }
}

extension LoomPhysicsPlugin {
    func syncDeformable(_ e: Element, origin: CGPoint, kind: ParticleKind, spec: LoomRecord) -> Bool {
        let key = ObjectIdentifier(e)
        let (layout, start) = center(of: e, origin: origin)
        if let model = deformables.first(where: { $0.element === e }), model.spec == e.style.body, model.size == e.frame.size {
            model.layout = layout
            model.dirty = true
            return true
        }
        if let index = deformables.firstIndex(where: { $0.element === e }) { removeDeformable(index) }
        let limit = view?.trust == .untrusted ? 96 : 384
        let used = deformables.reduce(0) { $0 + $1.body.positions.count }
        guard used + 8 <= limit, e.frame.width > 0, e.frame.height > 0 else { return false }
        let maximum = min(limit - used, ParticleBody.maxParticles)
        let count = Int(clamp(spec["particles"], Float(min(24, maximum)), 4...Float(maximum)))
        let initial = SIMD3(Float(start.x), Float(start.y), 0)
        let dimensions = SIMD3(Float(e.frame.width), Float(e.frame.height), 0)
        let velocity = LoomPhysicsMaterial.vector(spec["velocity"], dimensions: 2, limit: 20_000) ?? .zero
        var seed = config.seed
        for byte in e.style.id.utf8 { seed = (seed ^ UInt64(byte)) &* 1099511628211 }
        var body = ParticleBody(kind: kind, center: initial, size: dimensions, count: count,
                                pressure: clamp(spec["pressure"], 1, 0.1...2), compressibility: clamp(spec["compressibility"], 0.05, 0...20),
                                minimumMeasure: clamp(spec["minArea"], 0.55, 0.1...1), stiffness: clamp(spec["stiffness"], 0.65, 0.05...1),
                                tearRatio: clamp(spec["tear"], 0, 0...20), damping: clamp(spec["linearDamping"], 4, 0...60),
                                pinned: spec["pinned"]?.isTruthy ?? false, velocity: velocity, seed: seed)
        body.gravityScale = clamp(spec["gravityScale"], 1, -10...10)
        body.category = game.bits(spec["layer"]) ?? LoomPhysicsMaterial.bits(spec["category"], default: 1)
        body.mask = spec["collide"]?.isTruthy == false ? 0 : game.bits(spec["collidesWith"]) ?? LoomPhysicsMaterial.bits(spec["mask"], default: .max)
        let model = P2Deformable(element: e, spec: e.style.body, layout: layout, body: body, drag: spec["drag"]?.isTruthy ?? false)
        deformables.append(model)
        if let i = index[key] { remove(at: i) }
        return true
    }

    func removeDeformable(_ index: Int) {
        let model = deformables.remove(at: index)
        model.shape.remove(opacity: model.element.map { Float($0.style.opacity) })
        if grabbedDeformable?.model === model { grabbedDeformable = nil }
    }

    var deformablesAwake: Bool { deformables.contains { !$0.body.sleeping } }

    func stepDeformables(_ elapsed: Double) -> (alpha: Float, events: [(String, [Value])]) {
        guard !deformables.isEmpty else { return (1, []) }
        let h = 1.0 / 240
        deformableTime += min(max(elapsed, 0), 0.1)
        guard deformableTime >= h, deformablesAwake else { return (1, []) }
        let steps = min(8, Int(deformableTime / h))
        deformableTime = (deformableTime - Double(steps) * h).truncatingRemainder(dividingBy: h)
        let tracksSensors = handlers.contains("physicsSensorEnter") || handlers.contains("physicsSensorExit")
        var colliders: [ParticleCollider] = []
        var sensors: [ParticleSensor] = []
        for body in bodies where colliders.count + sensors.count < 64 {
            guard case let .record(r) = body.spec else { continue }
            let isSensor = r["type"]?.asString == "sensor" || r["sensor"]?.isTruthy == true
            if isSensor && !tracksSensors { continue }
            let geometry = P2BodyPlan.geometry(body.element, r, scale: config.scale)
            var half = SIMD3<Float>.zero
            var rounded: Float = 0
            switch geometry {
            case let .circle(_, radius): rounded = radius * config.scale
            default:
                guard let hull = P2GeometryBuilder.hull(geometry) else { continue }
                for vertex in hull.points {
                    half.x = max(half.x, abs(vertex.x * config.scale))
                    half.y = max(half.y, abs(vertex.y * config.scale))
                }
                rounded = hull.radius * config.scale
            }
            let position = world.position(body.id) * config.scale
            let collider = ParticleCollider(center: SIMD3(position.x, position.y, 0), half: half,
                                            rotation: simd_quatf(angle: world.angle(body.id), axis: SIMD3(0, 0, 1)), rounded: rounded,
                                            category: body.category, mask: body.mask, oneWay: !isSensor && r["oneWay"]?.isTruthy == true)
            if isSensor {
                sensors.append(ParticleSensor(key: body.id, name: body.element.style.id, shape: collider))
            } else {
                colliders.append(collider)
            }
        }
        let xmax = Float(containerSize.width), ymax = Float(containerSize.height)
        let gravity = world.gravity * config.scale
        let g = SIMD3(gravity.x, gravity.y, 0)
        var events: [(String, [Value])] = []
        let surfaces: [(P2Deformable, ParticleSurface)] = deformables.count > 1 ? deformables.compactMap {
            guard let surface = ParticleSurface($0.body) else { return nil }
            return ($0, surface)
        } : []
        for model in deformables where !model.body.sleeping {
            let category = model.body.category, mask = model.body.mask, scale = model.body.gravityScale
            let bounds = model.body.bounds
            let neighbors = surfaces.filter { other, surface in
                other !== model && surface.category & mask != 0 && surface.mask & category != 0 &&
                    surface.overlaps(lower: bounds.lower, upper: bounds.upper, radius: model.body.radius + 16)
            }.map { $0.1 }
            let obstacles = ParticleObstacles(colliders.filter { $0.category & mask != 0 && $0.mask & category != 0 }, radius: model.body.radius)
            let id = Value.string(model.element?.style.id ?? "")
            let applyBounds = config.bounds
            for _ in 0..<steps {
                let sleeping = model.body.sleeping
                model.body.step(gravity: g, acceleration: { p, v in
                    self.fieldAcceleration(p, velocity: v, gravity: g * scale, category: category)
                }, project: { p, previous, radius in
                    var result = p
                    for surface in neighbors { result = surface.project(result, radius: radius) }
                    result = obstacles.project(result, previous: previous)
                    if applyBounds {
                        result.x = min(max(result.x, radius), max(radius, xmax - radius))
                        result.y = min(max(result.y, radius), max(radius, ymax - radius))
                    }
                    return result
                })
                if tracksSensors {
                    model.sensors.track(model.body, sensors: sensors) { sensor, entered in
                        let event = entered ? "physicsSensorEnter" : "physicsSensorExit"
                        if self.handlers.contains(event) && events.count < Self.maxEventsPerFrame {
                            events.append((event, [.string(sensor), id]))
                        }
                    }
                }
                if model.body.torn > 0 && handlers.contains("physicsBreak") && events.count < Self.maxEventsPerFrame {
                    events.append(("physicsBreak", [id, .string("edge"), .double(Double(model.body.torn))]))
                }
                if model.body.sleeping && !sleeping && handlers.contains("physicsSleep") && events.count < Self.maxEventsPerFrame {
                    events.append(("physicsSleep", [id]))
                }
                if model.body.sleeping { break }
            }
            model.dirty = true
        }
        return (Float(deformableTime / h), events)
    }

    func appendDeformableIDs(from a: V2, to b: V2, into result: inout [String]) {
        guard !deformables.isEmpty else { return }
        let bounds = CGRect(x: CGFloat(min(a.x, b.x)), y: CGFloat(min(a.y, b.y)), width: CGFloat(abs(b.x - a.x)), height: CGFloat(abs(b.y - a.y)))
        for model in deformables {
            if let id = model.element?.style.id, !id.isEmpty, model.shape.intersects(bounds) { result.append(id) }
        }
    }

    func hitDeformable(_ point: SIMD3<Float>) -> P2Deformable? {
        deformables.reversed().first { model in
            let p = CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
            if model.body.kind == .soft, model.shape.contains(p) { return true }
            let reach = model.body.radius + 7
            return model.body.positions.contains { simd_distance_squared($0, point) <= reach * reach }
        }
    }
}
