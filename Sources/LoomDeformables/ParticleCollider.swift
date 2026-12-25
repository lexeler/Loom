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
    private struct BoxBlock {
        var loX = SIMD4<Float>(repeating: Float.infinity)
        var loY = SIMD4<Float>(repeating: Float.infinity)
        var loZ = SIMD4<Float>(repeating: Float.infinity)
        var hiX = SIMD4<Float>(repeating: -Float.infinity)
        var hiY = SIMD4<Float>(repeating: -Float.infinity)
        var hiZ = SIMD4<Float>(repeating: -Float.infinity)
    }

    private let count: Int
    private let minAllMaxMoveSq: Float
    private let allBoxLower: SIMD4<Float>
    private let allBoxUpper: SIMD4<Float>
    private let allSphereLower: SIMD4<Float>
    private let allSphereUpper: SIMD4<Float>
    private let boxBlocks: [BoxBlock]
    private let reaches: [ParticleReach]
    private let obstacles: [ParticleObstacle]

    public init(_ colliders: [ParticleCollider], radius: Float) {
        let n = colliders.count
        count = n
        var obs: [ParticleObstacle] = []
        var rch: [ParticleReach] = []
        obs.reserveCapacity(n)
        rch.reserveCapacity(n)
        var blocks = [BoxBlock](repeating: BoxBlock(), count: (n + 3) >> 2)
        var totalBoxLo = SIMD4<Float>(Float.infinity, Float.infinity, Float.infinity, 0)
        var totalBoxHi = SIMD4<Float>(-Float.infinity, -Float.infinity, -Float.infinity, 0)
        var totalSphLo = totalBoxLo
        var totalSphHi = totalBoxHi
        var minMove = Float.infinity
        for i in 0..<n {
            let c = colliders[i]
            obs.append(ParticleObstacle(c, radius: radius))
            let r = ParticleReach(c, radius: radius)
            rch.append(r)
            let b = i >> 2
            let lane = i & 3
            blocks[b].loX[lane] = r.box.lower.x
            blocks[b].loY[lane] = r.box.lower.y
            blocks[b].loZ[lane] = r.box.lower.z
            blocks[b].hiX[lane] = r.box.upper.x
            blocks[b].hiY[lane] = r.box.upper.y
            blocks[b].hiZ[lane] = r.box.upper.z
            totalBoxLo = simd_min(totalBoxLo, r.box.lower)
            totalBoxHi = simd_max(totalBoxHi, r.box.upper)
            totalSphLo = simd_min(totalSphLo, r.sphere.lower)
            totalSphHi = simd_max(totalSphHi, r.sphere.upper)
            if r.longestMoveSquared < minMove { minMove = r.longestMoveSquared }
        }
        obstacles = obs
        reaches = rch
        boxBlocks = blocks
        allBoxLower = totalBoxLo
        allBoxUpper = totalBoxHi
        allSphereLower = totalSphLo
        allSphereUpper = totalSphHi
        minAllMaxMoveSq = n > 0 ? minMove : -1
    }

    public func project(_ point: SIMD3<Float>, previous: SIMD3<Float>) -> SIMD3<Float> {
        guard count > 0 else { return point }
        var result = point
        let before = SIMD4(previous, 0)
        var now = SIMD4(result, 0)
        var segLower = simd_min(now, before)
        var segUpper = simd_max(now, before)
        var moveSquared = simd_distance_squared(result, previous)
        if moveSquared <= minAllMaxMoveSq {
            if any((segLower .> allBoxUpper) .| (segUpper .< allBoxLower)) { return point }
            var slx = SIMD4<Float>(repeating: segLower.x)
            var sly = SIMD4<Float>(repeating: segLower.y)
            var slz = SIMD4<Float>(repeating: segLower.z)
            var sux = SIMD4<Float>(repeating: segUpper.x)
            var suy = SIMD4<Float>(repeating: segUpper.y)
            var suz = SIMD4<Float>(repeating: segUpper.z)
            for b in 0..<boxBlocks.count {
                let blk = boxBlocks[b]
                let miss = (slx .> blk.hiX) .| (sly .> blk.hiY) .| (slz .> blk.hiZ)
                    .| (sux .< blk.loX) .| (suy .< blk.loY) .| (suz .< blk.loZ)
                if all(miss) { continue }
                let base = b << 2
                var movedInBlock = false
                for lane in 0..<4 {
                    let idx = base + lane
                    if idx >= count { break }
                    if movedInBlock {
                        if reaches[idx].isPassed(lower: segLower, upper: segUpper, moveSquared: moveSquared) { continue }
                    } else if miss[lane] {
                        continue
                    }
                    let next = obstacles[idx].resolve(result, previous: previous)
                    if next != result {
                        result = next
                        now = SIMD4(result, 0)
                        segLower = simd_min(now, before)
                        segUpper = simd_max(now, before)
                        moveSquared = simd_distance_squared(result, previous)
                        if moveSquared > minAllMaxMoveSq {
                            return projectRemainder(result, previous: previous, before: before, segLower: segLower, segUpper: segUpper, moveSquared: moveSquared, from: idx + 1)
                        }
                        slx = SIMD4<Float>(repeating: segLower.x)
                        sly = SIMD4<Float>(repeating: segLower.y)
                        slz = SIMD4<Float>(repeating: segLower.z)
                        sux = SIMD4<Float>(repeating: segUpper.x)
                        suy = SIMD4<Float>(repeating: segUpper.y)
                        suz = SIMD4<Float>(repeating: segUpper.z)
                        movedInBlock = true
                    }
                }
            }
            return result
        }
        if any((segLower .> allSphereUpper) .| (segUpper .< allSphereLower)) { return point }
        return projectRemainder(result, previous: previous, before: before, segLower: segLower, segUpper: segUpper, moveSquared: moveSquared, from: 0)
    }

    private func projectRemainder(_ start: SIMD3<Float>, previous: SIMD3<Float>, before: SIMD4<Float>,
                                  segLower initLower: SIMD4<Float>, segUpper initUpper: SIMD4<Float>,
                                  moveSquared initMove: Float, from startIndex: Int) -> SIMD3<Float> {
        var result = start
        var segLower = initLower
        var segUpper = initUpper
        var moveSquared = initMove
        for i in startIndex..<count {
            if reaches[i].isPassed(lower: segLower, upper: segUpper, moveSquared: moveSquared) { continue }
            let next = obstacles[i].resolve(result, previous: previous)
            if next != result {
                result = next
                let now = SIMD4(result, 0)
                segLower = simd_min(now, before)
                segUpper = simd_max(now, before)
                moveSquared = simd_distance_squared(result, previous)
            }
        }
        return result
    }
}

struct ParticleReach {
    struct Bounds {
        let lower: SIMD4<Float>
        let upper: SIMD4<Float>
    }

    let sphere: Bounds
    let box: Bounds
    let longestMoveSquared: Float

    init(_ collider: ParticleCollider, radius: Float) {
        let shell = radius + collider.rounded, center = collider.center, half = collider.half, rotation = collider.rotation
        let bound = simd_length(half + shell)
        sphere = Bounds(lower: SIMD4(center - bound, 0), upper: SIMD4(center + bound, 0))
        let v = rotation.vector
        let isIdentity = v.x == 0 && v.y == 0 && v.z == 0 && (v.w == 1 || v.w == -1)
        let margin = shell + simd_reduce_max(half + shell) * 0x1p-12
        let reach: SIMD3<Float>
        let isUnit: Bool
        if isIdentity {
            reach = simd_abs(half) + SIMD3(repeating: margin)
            isUnit = true
        } else {
            let x = rotation.act(SIMD3(half.x, 0, 0)), y = rotation.act(SIMD3(0, half.y, 0)), z = rotation.act(SIMD3(0, 0, half.z))
            reach = simd_abs(x) + simd_abs(y) + simd_abs(z) + SIMD3(repeating: margin)
            isUnit = abs(simd_length_squared(v) - 1) < 0x1p-18
        }
        let turned = reach + (simd_abs(center) + reach) * SIMD3(repeating: 0x1p-22)
        box = Bounds(lower: simd_max(SIMD4(center - turned, 0), sphere.lower), upper: simd_min(SIMD4(center + turned, 0), sphere.upper))
        let size = simd_reduce_max(reach)
        longestMoveSquared = isUnit && !collider.oneWay ? size * size : -1
    }

    @inline(__always) func isPassed(_ now: SIMD4<Float>, from before: SIMD4<Float>, moveSquared: Float) -> Bool {
        isPassed(lower: simd_min(now, before), upper: simd_max(now, before), moveSquared: moveSquared)
    }

    @inline(__always) func isPassed(lower: SIMD4<Float>, upper: SIMD4<Float>, moveSquared: Float) -> Bool {
        if any((lower .> sphere.upper) .| (upper .< sphere.lower)) { return true }
        return moveSquared <= longestMoveSquared && any((lower .> box.upper) .| (upper .< box.lower))
    }
}

struct ParticleObstacle {
    private let lower: SIMD3<Float>
    private let upper: SIMD3<Float>
    private let extent: SIMD3<Float>
    private let center: SIMD3<Float>
    private let half: SIMD3<Float>
    private let rotation: simd_quatf
    private let inverse: simd_quatf
    private let shell: Float
    private let oneWay: Bool
    private let is3D: Bool
    private let isIdentity: Bool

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
        let v = collider.rotation.vector
        isIdentity = v.x == 0 && v.y == 0 && v.z == 0 && (v.w == 1 || v.w == -1)
    }

    @inline(__always) func project(_ point: SIMD3<Float>, previous: SIMD3<Float>) -> SIMD3<Float> {
        guard !any(simd_min(point, previous) .> upper), !any(simd_max(point, previous) .< lower) else { return point }
        return resolve(point, previous: previous)
    }

    @inline(__always) func contains(_ point: SIMD3<Float>) -> Bool {
        guard !any(point .> upper), !any(point .< lower) else { return false }
        let local = isIdentity ? point - center : inverse.act(point - center)
        if oneWay {
            let surface = -half.y - shell
            guard local.y <= surface + 0.015, local.y > surface else { return false }
            return abs(local.x) < half.x + shell
        }
        guard !any(local .> extent), !any(local .< -extent) else { return false }
        let closest = simd_clamp(local, -half, half)
        return simd_length_squared(local - closest) < shell * shell
    }

    func resolve(_ point: SIMD3<Float>, previous: SIMD3<Float>) -> SIMD3<Float> {
        let local = isIdentity ? point - center : inverse.act(point - center)
        let old = isIdentity ? previous - center : inverse.act(previous - center)
        if oneWay {
            let surface = -half.y - shell
            guard old.y <= surface + 0.015, local.y > surface else { return point }
            let fraction = old.y < surface ? (surface - old.y) / (local.y - old.y) : 0
            let crossing = old.x + fraction * (local.x - old.x)
            guard abs(crossing) < half.x + shell else { return point }
            let out = SIMD3(local.x, surface, local.z)
            return center + (isIdentity ? out : rotation.act(out))
        }
        guard !any(simd_min(old, local) .> extent), !any(simd_max(old, local) .< -extent) else { return point }
        if old != local, shell > 0, let slide = sweep(from: old, to: local, shell: shell) {
            return center + (isIdentity ? slide : rotation.act(slide))
        }
        let closest = simd_clamp(local, -half, half)
        let delta = local - closest
        let squared = simd_length_squared(delta)
        guard squared < shell * shell else { return point }
        if squared > 0.00000001 {
            let out = closest + delta * (shell / squared.squareRoot())
            return center + (isIdentity ? out : rotation.act(out))
        }
        let room = half - simd_abs(local)
        let axis = room.x < room.y ? (is3D && room.z < room.x ? 2 : 0) : (is3D && room.z < room.y ? 2 : 1)
        var result = local
        result[axis] = (half[axis] + shell) * (local[axis] < 0 ? -1 : 1)
        return center + (isIdentity ? result : rotation.act(result))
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
            let worldNormal = isIdentity ? SIMD3<Float>(normal) : rotation.act(SIMD3<Float>(normal))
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
        next.reserveCapacity(touched.count)
        let bounds = body.bounds
        let lower = SIMD4(bounds.lower, 0), upper = SIMD4(bounds.upper, 0)
        let radius = body.radius
        let positions = body.positions
        for sensor in sensors {
            guard body.category & sensor.shape.mask != 0 && body.mask & sensor.shape.category != 0 else { continue }
            let c = sensor.shape
            let shell = radius + c.rounded
            let extent = c.half + shell
            let v = c.rotation.vector
            let isIdentity = v.x == 0 && v.y == 0 && v.z == 0 && (v.w == 1 || v.w == -1)
            if isIdentity, !c.oneWay {
                if any(bounds.lower .> c.center + extent) || any(bounds.upper .< c.center - extent) { continue }
            } else {
                let bound = simd_length(extent)
                if any(bounds.lower .> c.center + bound) || any(bounds.upper .< c.center - bound) { continue }
                if ParticleReach(c, radius: radius).isPassed(lower: lower, upper: upper, moveSquared: 0) { continue }
            }
            guard next[sensor.key] == nil else { continue }
            let obstacle = ParticleObstacle(c, radius: radius)
            var overlap = false
            for p in positions {
                if obstacle.contains(p) {
                    overlap = true
                    break
                }
            }
            if overlap {
                next[sensor.key] = sensor.name
                if touched[sensor.key] != sensor.name { report(sensor.name, true) }
            }
        }
        if !touched.isEmpty {
            var exited: [(Int32, String)] = []
            for (key, name) in touched where next[key] != name {
                exited.append((key, name))
            }
            if exited.count > 1 { exited.sort { $0.0 < $1.0 } }
            for (_, name) in exited { report(name, false) }
        }
        touched = next
    }
}
