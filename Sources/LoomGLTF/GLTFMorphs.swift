import LoomSIMD
import LoomModelPayload

struct GLTFMorphBinding {
    var meshes: [UInt32]
    let targets: Int
}

struct GLTFNormalMap {
    private let x: SIMD3<Double>
    private let y: SIMD3<Double>
    private let z: SIMD3<Double>

    init(_ m: GM4) {
        let linear = GLTFMath.linearPart(m)
        let a = SIMD3<Double>(linear.columns.0), b = SIMD3<Double>(linear.columns.1), c = SIMD3<Double>(linear.columns.2)
        let determinant = simd_dot(a, simd_cross(b, c))
        let volume = simd_length(a) * simd_length(b) * simd_length(c)
        let sign: Double = determinant < 0 && -determinant > 1e-7 * volume ? -1 : 1
        x = simd_cross(b, c) * sign
        y = simd_cross(c, a) * sign
        z = simd_cross(a, b) * sign
    }

    func callAsFunction(_ n: GF3) -> SIMD3<Double> {
        let v = SIMD3<Double>(n)
        return x * v.x + y * v.y + z * v.z
    }
}

extension GLTFMath {
    static let maxMorphNormal: Double = 1e6

    static func bake(_ m: GM4, normals: [Float], targets: inout [ModelPreviewPayload.MorphTarget]) {
        guard !targets.isEmpty else { return }
        let linear = linearPart(m)
        for k in targets.indices {
            var i = 0
            while i + 2 < targets[k].positions.count {
                let d = linear * GF3(targets[k].positions[i], targets[k].positions[i + 1], targets[k].positions[i + 2])
                targets[k].positions[i] = d.x; targets[k].positions[i + 1] = d.y; targets[k].positions[i + 2] = d.z
                i += 3
            }
        }
        guard targets.contains(where: { !$0.normals.isEmpty }) else { return }
        let map = GLTFNormalMap(m)
        var i = 0
        while i + 2 < normals.count {
            let length = simd_length(map(GF3(normals[i], normals[i + 1], normals[i + 2])))
            for k in targets.indices where i + 2 < targets[k].normals.count {
                var d = SIMD3<Double>.zero
                if length > 0, length.isFinite {
                    d = map(GF3(targets[k].normals[i], targets[k].normals[i + 1], targets[k].normals[i + 2])) / length
                    let reach = simd_length(d)
                    if !(reach <= maxMorphNormal) { d = reach.isFinite ? d * (maxMorphNormal / reach) : .zero }
                }
                targets[k].normals[i] = Float(d.x); targets[k].normals[i + 1] = Float(d.y); targets[k].normals[i + 2] = Float(d.z)
            }
            i += 3
        }
    }
}

extension GLTFDocument {
    func morphWeights(node: Int, meshIndex: Int) throws -> [Float]? {
        if let weights = nodes[node].weights { return weights }
        guard let raw = meshesJSON[meshIndex]["weights"] else { return nil }
        guard let arr = J.array(raw), arr.count <= options.maxMorphTargets, let weights = J.floats(raw, count: arr.count) else { throw GLTFError.malformed("mesh \(meshIndex) weights are invalid") }
        return weights
    }

    mutating func keepMorphs(_ p: JObject, node: Int, meshIndex: Int, copies: Int, mesh: inout ModelPreviewPayload.Mesh, what: String) throws {
        guard morphedNodes.contains(node), let raw = p["targets"] else { return }
        guard let list = J.array(raw), list.count <= options.maxMorphTargets else { throw GLTFError.malformed("\(what) morph targets are invalid") }
        guard !list.isEmpty else { return }
        var weights = Array((try morphWeights(node: node, meshIndex: meshIndex) ?? []).prefix(list.count))
        weights.append(contentsOf: repeatElement(0, count: list.count - weights.count))
        try GLTFMorphLimits.check(weights, what: what)
        var targets: [ModelPreviewPayload.MorphTarget] = []
        targets.reserveCapacity(list.count)
        for (k, raw) in list.enumerated() {
            guard let target = J.object(raw) else { throw GLTFError.malformed("\(what) morph target is not an object") }
            let positions = try morphDeltas(target, "POSITION", count: mesh.positions.count, what: "\(what) target \(k)")
            let normals = mesh.normals.isEmpty ? [] : try morphDeltas(target, "NORMAL", count: mesh.normals.count, what: "\(what) target \(k)")
            try GLTFMorphLimits.spend(positions.count + normals.count, copies: copies, from: &morphRoom)
            targets.append(.init(positions: positions, normals: normals))
        }
        mesh.morphTargets = targets
        mesh.morphWeights = weights
    }

    private func morphDeltas(_ target: JObject, _ key: String, count: Int, what: String) throws -> [Float] {
        guard let accessor = try J.optionalIndex(target, key, below: store.accessors.count, what: what) else { return [] }
        guard store.count(accessor) == count / 3 else { throw GLTFError.malformed("\(what) count differs from POSITION") }
        let deltas = try store.floats(accessor, [.vec3], what: "\(what) \(key)")
        for d in deltas where !(abs(d) <= ModelPreviewPayload.maxPositionMagnitude) {
            throw GLTFError.limitExceeded("\(what) \(key) is beyond ±\(ModelPreviewPayload.maxPositionMagnitude)")
        }
        return deltas.contains { $0 != 0 } ? deltas : []
    }

    mutating func bindMorphs(of mesh: ModelPreviewPayload.Mesh, node: Int, at index: Int, what: String) throws {
        let targets = mesh.morphTargets.count
        guard targets > 0 else { return }
        var binding = morphBindings[node] ?? GLTFMorphBinding(meshes: [], targets: targets)
        guard binding.targets == targets else { throw GLTFError.malformed("\(what) morph target count differs from the other primitives") }
        binding.meshes.append(UInt32(index))
        morphBindings[node] = binding
    }
}

enum GLTFMorphLimits {
    static func check(_ weights: [Float], what: String) throws {
        for w in weights where !(abs(w) <= ModelPreviewPayload.maxMorphWeight) {
            throw GLTFError.limitExceeded("\(what) morph weights are beyond ±\(ModelPreviewPayload.maxMorphWeight)")
        }
    }

    static func spend(_ floats: Int, copies: Int, from room: inout Int) throws {
        let (total, o1) = floats.multipliedReportingOverflow(by: copies)
        let (bytes, o2) = total.multipliedReportingOverflow(by: 4)
        guard !o1, !o2, bytes <= room else { throw GLTFError.limitExceeded("morph data is larger than the limit") }
        room -= bytes
    }
}
