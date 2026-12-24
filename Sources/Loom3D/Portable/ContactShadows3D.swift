import LoomSIMD

struct ContactShadows3D {
    private static let limit = 4

    private struct Capsule {
        let distance: Float
        let a: F4
        let b: F4
        let radius: Float
        let center: F4
        let axis: F4
        let ambientReachSquared: Float
        let pointReachSquared: Float

        init(distance: Float, a: F4, b: F4, radius: Float) {
            self.distance = distance
            self.a = a
            self.b = b
            self.radius = radius
            center = (a + b) * 0.5
            axis = b - a
            let reach = axis.y * 0.5 + radius * 5
            ambientReachSquared = reach * reach
            let span = axis.y * 0.5 + radius * 12
            pointReachSquared = span * span
        }
    }

    private var capsules: [Capsule] = []

    var count: Int { capsules.count }

    mutating func consider(_ node: Node3D, around target: F3) {
        guard node.shown, node.hasBounds, node.castShadow, let skeleton = node.modelAsset?.skeleton, !skeleton.joints.isEmpty else { return }
        let width = min(node.hi.x - node.lo.x, node.hi.z - node.lo.z), height = node.hi.y - node.lo.y
        guard width > 0.01, height > 0.01 else { return }
        let x = (node.lo.x + node.hi.x) / 2, z = (node.lo.z + node.hi.z) / 2
        let distance = simd_length(F3(x, target.y, z) - target)
        let index = capsules.firstIndex { distance < $0.distance } ?? count
        guard index < Self.limit else { return }
        let radius = min(width * 0.35, height * 0.45)
        let a = F4(x, node.lo.y + radius, z, 0), b = F4(x, max(a.y, node.hi.y - radius), z, 0)
        if capsules.isEmpty { capsules.reserveCapacity(Self.limit) }
        if count == Self.limit { capsules.removeLast() }
        capsules.insert(Capsule(distance: distance, a: a, b: b, radius: radius), at: index)
    }

    var packed: SIMD64<Float> {
        var values = SIMD64<Float>()
        for (k, o) in capsules.enumerated() {
            values[k * 8 + 0] = o.a.x; values[k * 8 + 1] = o.a.y; values[k * 8 + 2] = o.a.z; values[k * 8 + 3] = o.radius
            values[k * 8 + 4] = o.b.x; values[k * 8 + 5] = o.b.y; values[k * 8 + 6] = o.b.z
        }
        return values
    }

    func ambient(at world: F4, normal: F4) -> Float {
        var keep: Float = 1
        for capsule in capsules {
            let offset = world - capsule.center
            guard simd_dot(offset, offset) <= capsule.ambientReachSquared else { continue }
            let axis = capsule.axis, r = capsule.radius
            let fraction = (world.y - capsule.a.y) * axis.y / max(axis.y * axis.y, 1e-6)
            let delta = capsule.a + axis * min(1, max(0, fraction)) - world
            let length = simd_dot(delta, delta).squareRoot()
            guard length >= 1e-4, length <= r * 6 else { continue }
            let facing = max(simd_dot(normal, delta / length), 0)
            keep *= 1 - min(1, facing * min(r * r / (length * length), 1)) * 0.8
        }
        return keep
    }

    func visibility(at world: F4, direction: F4, distance: Float) -> Float {
        var keep: Float = 1
        for capsule in capsules {
            let offset = world - capsule.center
            guard simd_dot(offset, offset) <= capsule.pointReachSquared else { continue }
            let axis = capsule.axis, origin = world - capsule.a
            let along = axis.y * direction.y
            let denominator = axis.y * axis.y - along * along
            let numerator = axis.y * origin.y - simd_dot(direction, origin) * along
            let fraction = denominator > 1e-6 ? min(1, max(0, numerator / denominator)) : 0
            let delta = world - (capsule.a + axis * fraction)
            let projected = simd_dot(delta, direction)
            let radiusSquared = capsule.radius * capsule.radius
            let discriminant = projected * projected - (simd_dot(delta, delta) - radiusSquared)
            let hit = -projected - max(discriminant, 0).squareRoot()
            guard hit > 0, hit <= distance else { continue }
            let gap = max(0, radiusSquared - discriminant).squareRoot() - capsule.radius
            let t = min(1, max(0, 7.5 * gap / hit))
            keep *= t * t * (3 - 2 * t)
        }
        return keep
    }
}
