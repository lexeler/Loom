import LoomSIMD
import LoomModelPayload

public struct MorphTarget3D {
    public let vertices: [UInt32]
    public let positions: [F3]
    public let normals: [F3]
}

public final class ModelMorph3D {
    public let targets: [MorphTarget3D]
    public let rest: [Float]
    private let touched: [UInt32]

    init?(_ mesh: ModelPreviewPayload.Mesh) {
        guard !mesh.morphTargets.isEmpty, mesh.morphWeights.count == mesh.morphTargets.count else { return nil }
        rest = mesh.morphWeights
        targets = mesh.morphTargets.map { Self.sparse($0, normals: mesh.normals, count: mesh.vertexCount) }
        var marks = [Bool](repeating: false, count: mesh.vertexCount)
        for target in targets {
            for v in target.vertices { marks[Int(v)] = true }
        }
        touched = marks.indices.filter { marks[$0] }.map { UInt32($0) }
    }

    private static func sparse(_ target: ModelPreviewPayload.MorphTarget, normals: [Float], count: Int) -> MorphTarget3D {
        let hasPositions = target.positions.count == count * 3
        let hasNormals = target.normals.count == count * 3 && normals.count == count * 3
        guard hasPositions || hasNormals else { return MorphTarget3D(vertices: [], positions: [], normals: []) }
        var vertices: [UInt32] = []
        var moves: [F3] = [], turns: [F3] = []
        for i in 0 ..< count {
            let b = i * 3
            let move = hasPositions ? F3(target.positions[b], target.positions[b + 1], target.positions[b + 2]) : .zero
            var turn = F3.zero
            if hasNormals {
                let length = simd_length(F3(normals[b], normals[b + 1], normals[b + 2]))
                if length > 1e-6 { turn = F3(target.normals[b], target.normals[b + 1], target.normals[b + 2]) / length }
            }
            guard move != .zero || turn != .zero else { continue }
            vertices.append(UInt32(i))
            moves.append(move)
            if hasNormals { turns.append(turn) }
        }
        return MorphTarget3D(vertices: vertices, positions: moves, normals: turns)
    }

    var byteCost: Int {
        targets.reduce((rest.count + touched.count) * 4) { $0 + $1.vertices.count * 4 + ($1.positions.count + $1.normals.count) * MemoryLayout<F3>.stride }
    }

    private func change(_ k: Int, _ weights: ArraySlice<Float>) -> Float {
        weights[weights.startIndex + k] - rest[k]
    }

    public func moves(_ weights: ArraySlice<Float>) -> Bool {
        guard weights.count == rest.count else { return false }
        return targets.indices.contains { change($0, weights) != 0 && !targets[$0].vertices.isEmpty }
    }

    @discardableResult
    public func apply(_ weights: ArraySlice<Float>, to base: [ModelVertex3D], into out: inout [ModelVertex3D]) -> Bool {
        guard moves(weights) else { return false }
        if out.count == base.count {
            for v in touched { out[Int(v)] = base[Int(v)] }
        } else {
            out = base
        }
        for (k, target) in targets.enumerated() {
            let w = change(k, weights)
            guard w != 0, target.vertices.last.map({ Int($0) < out.count }) == true else { continue }
            for i in target.vertices.indices {
                let v = Int(target.vertices[i]), move = target.positions[i] * w
                out[v].px += move.x
                out[v].py += move.y
                out[v].pz += move.z
            }
            for i in target.normals.indices {
                let v = Int(target.vertices[i]), turn = target.normals[i] * w
                out[v].nx += turn.x
                out[v].ny += turn.y
                out[v].nz += turn.z
            }
        }
        for (k, target) in targets.enumerated() where change(k, weights) != 0 && !target.normals.isEmpty {
            for index in target.vertices where Int(index) < out.count {
                let v = Int(index)
                let n = F3(out[v].nx, out[v].ny, out[v].nz), length = simd_length(n)
                let unit = length > 1e-6 && length.isFinite ? n / length : F3(base[v].nx, base[v].ny, base[v].nz)
                out[v].nx = unit.x
                out[v].ny = unit.y
                out[v].nz = unit.z
            }
        }
        return true
    }
}

final class MorphedMesh3D {
    private(set) var vertices: [ModelVertex3D] = []
    private var weights: [Float] = []
    var upload: ModelUpload3D?

    func update(_ morph: ModelMorph3D, _ weights: ArraySlice<Float>, base: [ModelVertex3D]) {
        guard !self.weights.elementsEqual(weights) else { return }
        self.weights = Array(weights)
        morph.apply(weights, to: base, into: &vertices)
        upload = nil
    }
}

struct MorphReach3D {
    private let lo: [F3]
    private let hi: [F3]

    static func all(_ payload: ModelPreviewPayload) -> [MorphReach3D?] {
        var ranges = payload.meshes.map { $0.morphWeights.map { ($0, $0) } }
        for clip in payload.morphClips {
            for track in clip.tracks {
                let mesh = Int(track.meshIndex), targets = ranges[mesh].count
                for (i, weight) in track.weights.enumerated() {
                    let range = ranges[mesh][i % targets]
                    ranges[mesh][i % targets] = (min(range.0, weight), max(range.1, weight))
                }
            }
        }
        return zip(payload.meshes, ranges).map { MorphReach3D($0, $1) }
    }

    private init?(_ mesh: ModelPreviewPayload.Mesh, _ ranges: [(Float, Float)]) {
        guard ranges.contains(where: { $0.0 != $0.1 }) else { return nil }
        var lo = [F3](repeating: .zero, count: mesh.vertexCount), hi = lo
        for (k, target) in mesh.morphTargets.enumerated() where target.positions.count == mesh.positions.count {
            let from = ranges[k].0 - mesh.morphWeights[k], to = ranges[k].1 - mesh.morphWeights[k]
            guard from != to else { continue }
            for i in lo.indices {
                let move = F3(target.positions[i * 3], target.positions[i * 3 + 1], target.positions[i * 3 + 2])
                lo[i] += simd_min(move * from, move * to)
                hi[i] += simd_max(move * from, move * to)
            }
        }
        self.lo = lo
        self.hi = hi
    }

    func box(_ vertex: Int, _ p: F3) -> (F3, F3) { (p + lo[vertex], p + hi[vertex]) }
}
