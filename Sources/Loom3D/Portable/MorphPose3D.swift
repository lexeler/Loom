import LoomModelPayload

public struct MorphTrack3D {
    public let submesh: Int
    public let targets: Int
    public let times: [Float]
    public let weights: [Float]

    func segment(at time: Float, near key: inout Int) -> (lo: Int, hi: Int, u: Float) {
        let last = times.count - 1
        if last <= 0 || time <= times[0] { return (0, 0, 0) }
        if time >= times[last] { return (last, last, 0) }
        var lo = 0
        var hi = last
        if key < last, times[key] <= time, times[key + 1] > time {
            (lo, hi) = (key, key + 1)
        }
        while lo + 1 < hi {
            let mid = (lo + hi) >> 1
            if times[mid] <= time { lo = mid } else { hi = mid }
        }
        key = lo
        let span = times[hi] - times[lo]
        return (lo, hi, span > 1e-7 ? max(0, min(1, (time - times[lo]) / span)) : 0)
    }

    @inline(__always)
    func weight(_ target: Int, _ segment: (lo: Int, hi: Int, u: Float)) -> Float {
        let from = weights[segment.lo * targets + target]
        return segment.u > 0 ? from + (weights[segment.hi * targets + target] - from) * segment.u : from
    }
}

struct MorphLayout3D {
    let offsets: [Int]
    let rest: [Float]
    let joints: [Int]

    init?(_ meshes: [ModelPreviewPayload.Mesh], jointCount: Int) {
        guard meshes.contains(where: { !$0.morphTargets.isEmpty }) else { return nil }
        var offsets = [0]
        offsets.reserveCapacity(meshes.count + 1)
        var rest: [Float] = []
        var joints = [Int](repeating: -1, count: meshes.count)
        for (i, mesh) in meshes.enumerated() {
            rest.append(contentsOf: mesh.morphWeights)
            offsets.append(rest.count)
            if !mesh.morphTargets.isEmpty { joints[i] = Self.heaviestJoint(of: mesh, jointCount: jointCount) }
        }
        self.offsets = offsets
        self.rest = rest
        self.joints = joints
    }

    private static func heaviestJoint(of mesh: ModelPreviewPayload.Mesh, jointCount: Int) -> Int {
        guard jointCount > 0, mesh.jointIndices.count == mesh.jointWeights.count else { return -1 }
        var totals = [Float](repeating: 0, count: jointCount)
        for (joint, weight) in zip(mesh.jointIndices, mesh.jointWeights) where Int(joint) < jointCount { totals[Int(joint)] += weight }
        var best = -1
        for j in totals.indices where totals[j] > (best < 0 ? 0 : totals[best]) { best = j }
        return best
    }
}

struct MorphPose3D {
    let layout: MorphLayout3D
    private(set) var weights: [Float]
    private var origin: [Float]

    init(_ layout: MorphLayout3D) {
        self.layout = layout
        weights = layout.rest
        origin = layout.rest
    }

    func range(of submesh: Int) -> Range<Int> {
        guard submesh >= 0, submesh + 1 < layout.offsets.count else { return 0 ..< 0 }
        return layout.offsets[submesh] ..< layout.offsets[submesh + 1]
    }

    mutating func pose(_ tracks: [MorphTrack3D], at time: Float) {
        Self.pose(tracks, at: time, layout, into: &weights)
    }

    mutating func capture() {
        for i in weights.indices { origin[i] = weights[i] }
    }

    mutating func poseOrigin(_ tracks: [MorphTrack3D], at time: Float) {
        Self.pose(tracks, at: time, layout, into: &origin)
    }

    mutating func blendFromOrigin(_ alpha: Float) {
        for i in weights.indices { weights[i] = origin[i] + (weights[i] - origin[i]) * alpha }
    }

    mutating func mix(_ tracks: [MorphTrack3D], at time: Float, weight: Float, mask: [Float]) {
        var key = 0
        for track in tracks {
            let w = share(of: track, weight, mask)
            guard w > 0 else { continue }
            let segment = track.segment(at: time, near: &key), base = layout.offsets[track.submesh]
            for k in 0 ..< track.targets {
                let value = track.weight(k, segment)
                weights[base + k] = w >= 1 ? value : weights[base + k] + (value - weights[base + k]) * w
            }
        }
    }

    mutating func add(_ tracks: [MorphTrack3D], at time: Float, weight: Float, mask: [Float]) {
        var key = 0
        for track in tracks {
            let w = share(of: track, weight, mask)
            guard w > 0 else { continue }
            let segment = track.segment(at: time, near: &key), base = layout.offsets[track.submesh]
            for k in 0 ..< track.targets { weights[base + k] += (track.weight(k, segment) - track.weights[k]) * w }
        }
    }

    private func share(of track: MorphTrack3D, _ weight: Float, _ mask: [Float]) -> Float {
        guard !mask.isEmpty else { return weight }
        let joint = layout.joints[track.submesh]
        return joint >= 0 && joint < mask.count ? weight * mask[joint] : 0
    }

    private static func pose(_ tracks: [MorphTrack3D], at time: Float, _ layout: MorphLayout3D, into weights: inout [Float]) {
        for i in weights.indices { weights[i] = layout.rest[i] }
        var key = 0
        for track in tracks {
            let segment = track.segment(at: time, near: &key), base = layout.offsets[track.submesh]
            for k in 0 ..< track.targets { weights[base + k] = track.weight(k, segment) }
        }
    }
}
