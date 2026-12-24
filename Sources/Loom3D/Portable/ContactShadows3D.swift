import LoomSIMD

struct ContactShadows3D {
    private static let limit = 4

    private struct Capsule {
        let distance: Float
        let a: F4
        let b: F4
        let radius: Float
        let center: F4
        let axis: Float
        let axisSquared: Float
        let radiusSquared: Float
        let ambientReachSquared: Float
        let pointReachSquared: Float

        init(distance: Float, a: F4, b: F4, radius: Float) {
            self.distance = distance
            self.a = a
            self.b = b
            self.radius = radius
            center = (a + b) * 0.5
            axis = b.y - a.y
            axisSquared = axis * axis
            radiusSquared = radius * radius
            let reach = axis * 0.5 + radius * 5
            ambientReachSquared = reach * reach
            let span = axis * 0.5 + radius * 12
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
            let fraction = (world.y - capsule.a.y) * axis / max(capsule.axisSquared, 1e-6)
            var delta = capsule.a - world
            if fraction > 0 { delta.y = capsule.a.y + axis * min(1, fraction) - world.y }
            let length = simd_dot(delta, delta).squareRoot()
            guard length >= 1e-4, length <= r * 6 else { continue }
            let facing = max(simd_dot(normal, delta / length), 0)
            keep *= 1 - min(1, facing * min(capsule.radiusSquared / (length * length), 1)) * 0.8
        }
        return keep
    }

    func visibility(at world: F4, direction: F4, distance: Float) -> Float {
        var keep: Float = 1
        for capsule in capsules {
            let offset = world - capsule.center
            guard simd_dot(offset, offset) <= capsule.pointReachSquared else { continue }
            let axis = capsule.axis
            var delta = world - capsule.a
            let along = axis * direction.y
            let denominator = capsule.axisSquared - along * along
            var projected = simd_dot(delta, direction)
            let numerator = axis * delta.y - projected * along
            if numerator > 0, denominator > 1e-6 {
                delta.y = world.y - (capsule.a.y + axis * min(1, numerator / denominator))
                projected = simd_dot(delta, direction)
            }
            guard projected < 0 else { continue }
            let radiusSquared = capsule.radiusSquared
            let discriminant = projected * projected - (simd_dot(delta, delta) - radiusSquared)
            let hit = discriminant > 0 ? -projected - discriminant.squareRoot() : -projected
            guard hit > 0, hit <= distance else { continue }
            let gap = max(0, radiusSquared - discriminant).squareRoot() - capsule.radius
            let width = 7.5 * gap
            guard width < hit else { continue }
            if width <= 0 { return 0 }
            let t = width / hit
            keep *= t * t * (3 - 2 * t)
        }
        return keep
    }
}
