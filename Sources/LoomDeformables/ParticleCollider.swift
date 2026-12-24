import LoomSIMD

public struct ParticleCollider {
    public var center: SIMD3<Float>
    public var half: SIMD3<Float>
    public var rotation: simd_quatf
    public var rounded: Float
    public var category: UInt32
    public var mask: UInt32
    public var oneWay: Bool
    public var is3D: Bool

    public init(center: SIMD3<Float>, half: SIMD3<Float>, rotation: simd_quatf,
                rounded: Float = 0, category: UInt32 = 1, mask: UInt32 = .max,
                oneWay: Bool = false, is3D: Bool = false) {
        self.center = center
        self.half = half
        self.rotation = rotation
        self.rounded = rounded
        self.category = category
        self.mask = mask
        self.oneWay = oneWay
        self.is3D = is3D
    }

    public func project(_ point: SIMD3<Float>, previous: SIMD3<Float>, radius: Float) -> SIMD3<Float> {
        ParticleObstacle(self, radius: radius).project(point, previous: previous)
    }
}

public struct ParticleObstacles {
    private let reaches: [(lower: SIMD4<Float>, upper: SIMD4<Float>)]
    private let obstacles: [ParticleObstacle]

    public init(_ colliders: [ParticleCollider], radius: Float) {
        obstacles = colliders.map { ParticleObstacle($0, radius: radius) }
        reaches = obstacles.map { (SIMD4($0.lower, 0), SIMD4($0.upper, 0)) }
    }

    public func project(_ point: SIMD3<Float>, previous: SIMD3<Float>) -> SIMD3<Float> {
        var result = point
        let before = SIMD4(previous, 0)
        for i in reaches.indices {
            let now = SIMD4(result, 0)
            let outside = (simd_min(now, before) .> reaches[i].upper) .| (simd_max(now, before) .< reaches[i].lower)
            if !any(outside) { result = obstacles[i].resolve(result, previous: previous) }
        }
        return result
    }
}

struct ParticleObstacle {
    let lower: SIMD3<Float>
    let upper: SIMD3<Float>
    private let extent: SIMD3<Float>
    private let center: SIMD3<Float>
    private let half: SIMD3<Float>
    private let rotation: simd_quatf
    private let inverse: simd_quatf
    private let shell: Float
    private let oneWay: Bool
    private let is3D: Bool

    init(_ collider: ParticleCollider, radius: Float) {
        center = collider.center
        half = collider.half
        rotation = collider.rotation
        inverse = collider.rotation.conjugate
        shell = radius + collider.rounded
        extent = collider.half + shell
        let bound = simd_length(extent)
        lower = collider.center - bound
        upper = collider.center + bound
        oneWay = collider.oneWay
        is3D = collider.is3D
    }

    @inline(__always) func project(_ point: SIMD3<Float>, previous: SIMD3<Float>) -> SIMD3<Float> {
        guard !any(simd_min(point, previous) .> upper), !any(simd_max(point, previous) .< lower) else { return point }
        return resolve(point, previous: previous)
    }

    func resolve(_ point: SIMD3<Float>, previous: SIMD3<Float>) -> SIMD3<Float> {
        let local = inverse.act(point - center)
        let old = inverse.act(previous - center)
        if oneWay {
            let surface = -half.y - shell
            guard old.y <= surface + 0.015, local.y > surface else { return point }
            let fraction = old.y < surface ? (surface - old.y) / (local.y - old.y) : 0
            let crossing = old.x + fraction * (local.x - old.x)
            guard abs(crossing) < half.x + shell else { return point }
            return center + rotation.act(SIMD3(local.x, surface, local.z))
        }
        guard !any(simd_min(old, local) .> extent), !any(simd_max(old, local) .< -extent) else { return point }
        if old != local, shell > 0, let slide = sweep(from: old, to: local, shell: shell) {
            return center + rotation.act(slide)
        }
        let closest = simd_clamp(local, -half, half)
        let delta = local - closest
        let squared = simd_length_squared(delta)
        guard squared < shell * shell else { return point }
        if squared > 0.00000001 {
            return center + rotation.act(closest + delta * (shell / squared.squareRoot()))
        }
        let room = half - simd_abs(local)
        let axis = room.x < room.y ? (is3D && room.z < room.x ? 2 : 0) : (is3D && room.z < room.y ? 2 : 1)
        var result = local
        result[axis] = (half[axis] + shell) * (local[axis] < 0 ? -1 : 1)
        return center + rotation.act(result)
    }

    private func sweep(from old: SIMD3<Float>, to local: SIMD3<Float>, shell: Float) -> SIMD3<Float>? {
        let start = SIMD3<Double>(old)
        let end = SIMD3<Double>(local)
        let motion = end - start
        let box = SIMD3<Double>(half)
        let radius = Double(shell)
        let initial = start - simd_clamp(start, -box, box)
        let distance = simd_length(initial)
        guard distance > 0, simd_dot(initial, motion) < 0 else { return nil }
        if distance <= radius {
            let normal = initial / distance
            let worldNormal = rotation.act(SIMD3<Float>(normal))
            let scale = simd_dot(simd_abs(normal), simd_abs(start)) + Double(simd_dot(simd_abs(worldNormal), simd_abs(center)))
            let tolerance = 2 * Double(Float.ulpOfOne) * scale
            guard radius - distance <= tolerance else { return nil }
            return SIMD3<Float>(end + normal * (radius - distance - simd_dot(normal, motion)))
        }
        var lower = 0.0
        while lower < 1 {
            var upper = 1.0
            for axis in 0..<3 where motion[axis] != 0 {
                let a = (-box[axis] - start[axis]) / motion[axis]
                let b = (box[axis] - start[axis]) / motion[axis]
                if a > lower { upper = min(upper, a) }
                if b > lower { upper = min(upper, b) }
            }
            let midpoint = start + motion * ((lower + upper) * 0.5)
            let offset = midpoint - simd_clamp(midpoint, -box, box)
            let slope = motion.replacing(with: SIMD3<Double>.zero, where: offset .== SIMD3<Double>.zero)
            let speedSquared = simd_length_squared(slope)
            guard speedSquared > 0 else { return nil }
            let nearestTime = -simd_dot(offset, slope) / speedSquared
            let halfSpan = (upper - lower) * 0.5
            guard nearestTime > -halfSpan else { return nil }
            let minimum = offset + slope * min(nearestTime, halfSpan)
            if simd_length_squared(minimum) < radius * radius {
                let perpendicular = offset + slope * nearestTime
                let depth = max(0, radius * radius - simd_length_squared(perpendicular))
                let normal = (perpendicular - slope * (depth / speedSquared).squareRoot()) / radius
                let support = simd_dot(simd_abs(normal), box) + radius
                return SIMD3<Float>(end + normal * (support - simd_dot(normal, end)))
            }
            lower = upper
        }
        return nil
    }
}

public struct ParticleSensor {
    public let key: Int32
    public let name: String
    public let shape: ParticleCollider

    public init(key: Int32, name: String, shape: ParticleCollider) {
        self.key = key
        self.name = name
        self.shape = shape
    }
}

public struct ParticleSensorTracker {
    private var touched: [Int32: String] = [:]

    public init() {}

    public mutating func track(_ body: ParticleBody, sensors: [ParticleSensor], report: (String, Bool) -> Void) {
        guard !sensors.isEmpty || !touched.isEmpty else { return }
        var next: [Int32: String] = [:]
        for sensor in sensors where next[sensor.key] == nil {
            guard body.category & sensor.shape.mask != 0 && body.mask & sensor.shape.category != 0 else { continue }
            let overlap = body.positions.contains { sensor.shape.project($0, previous: $0, radius: body.radius) != $0 }
            if overlap {
                next[sensor.key] = sensor.name
                if touched[sensor.key] != sensor.name { report(sensor.name, true) }
            }
        }
        for (key, name) in touched.sorted(by: { $0.key < $1.key }) where next[key] != name { report(name, false) }
        touched = next
    }
}
