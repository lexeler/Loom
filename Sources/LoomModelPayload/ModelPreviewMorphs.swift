extension ModelPreviewPayload {
    public static let maxMorphWeight: Float = 1000
    public static let maxMorphTargets = 64

    public struct MorphTarget: Equatable {
        public var positions: [Float]
        public var normals: [Float]

        public init(positions: [Float] = [], normals: [Float] = []) {
            self.positions = positions
            self.normals = normals
        }
    }

    public struct MorphTrack: Equatable {
        public var meshIndex: UInt32
        public var times: [Float]
        public var weights: [Float]

        public init(meshIndex: UInt32, times: [Float], weights: [Float]) {
            self.meshIndex = meshIndex
            self.times = times
            self.weights = weights
        }
    }

    public struct MorphClip: Equatable {
        public var name: String
        public var duration: Float
        public var tracks: [MorphTrack]

        public init(name: String, duration: Float, tracks: [MorphTrack]) {
            self.name = name
            self.duration = duration
            self.tracks = tracks
        }
    }

    func validateMorphs(limits: ModelPreviewLimits) throws {
        var room = limits.maxPayloadBytes / 4
        func spend(_ floats: Int) throws {
            guard floats <= room else { throw ModelPreviewPayloadError.limitExceeded }
            room -= floats
        }
        for mesh in meshes where !mesh.morphTargets.isEmpty || !mesh.morphWeights.isEmpty {
            guard mesh.morphWeights.count == mesh.morphTargets.count, Self.areMorphWeights(mesh.morphWeights) else {
                throw ModelPreviewPayloadError.malformed
            }
            guard mesh.morphTargets.count <= Self.maxMorphTargets else { throw ModelPreviewPayloadError.limitExceeded }
            try spend(mesh.morphWeights.count)
            for target in mesh.morphTargets {
                guard target.positions.isEmpty || target.positions.count == mesh.positions.count,
                      target.normals.isEmpty || target.normals.count == mesh.normals.count else {
                    throw ModelPreviewPayloadError.malformed
                }
                try spend(target.positions.count)
                try spend(target.normals.count)
                guard target.positions.allSatisfy({ abs($0) <= Self.maxPositionMagnitude }),
                      target.normals.allSatisfy({ abs($0) <= Self.maxPositionMagnitude }) else {
                    throw ModelPreviewPayloadError.malformed
                }
            }
        }
        guard morphClips.count <= limits.maxAnimationClips else { throw ModelPreviewPayloadError.limitExceeded }
        var names = Set<String>()
        var keyframes = 0
        for clip in morphClips {
            guard Self.isValidName(clip.name, maxBytes: limits.maxNameBytes), names.insert(clip.name).inserted,
                  clip.duration >= 0, clip.duration <= limits.maxAnimationDuration, !clip.tracks.isEmpty else {
                throw ModelPreviewPayloadError.malformed
            }
            var seen = Set<UInt32>()
            for track in clip.tracks {
                guard track.meshIndex < UInt32(clamping: meshes.count), seen.insert(track.meshIndex).inserted else {
                    throw ModelPreviewPayloadError.malformed
                }
                let targets = meshes[Int(track.meshIndex)].morphTargets.count
                let keys = track.times.count
                guard targets > 0, keys > 0, track.weights.count % targets == 0, track.weights.count / targets == keys else {
                    throw ModelPreviewPayloadError.malformed
                }
                guard keys <= limits.maxKeyframesPerTrack, keys <= limits.maxTotalKeyframes - keyframes else {
                    throw ModelPreviewPayloadError.limitExceeded
                }
                keyframes += keys
                try spend(keys)
                try spend(track.weights.count)
                var previous: Float = 0
                for time in track.times {
                    guard time >= previous, time <= clip.duration + 0.01 else { throw ModelPreviewPayloadError.malformed }
                    previous = time
                }
                guard Self.areMorphWeights(track.weights) else { throw ModelPreviewPayloadError.malformed }
            }
        }
    }

    private static func areMorphWeights(_ weights: [Float]) -> Bool {
        weights.allSatisfy { abs($0) <= maxMorphWeight }
    }

    var hasMorphs: Bool { meshes.contains { !$0.morphTargets.isEmpty } }

    static func write(_ targets: [MorphTarget], weights: [Float], to writer: inout ModelPreviewWriter) {
        writer.u32(UInt32(targets.count))
        writer.floats(weights)
        for target in targets {
            writer.u32((target.positions.isEmpty ? 0 : 1) | (target.normals.isEmpty ? 0 : 2))
            writer.floats(target.positions)
            writer.floats(target.normals)
        }
    }

    static func readMorphs(_ reader: inout ModelPreviewReader, vertexCount: Int) throws -> ([MorphTarget], [Float]) {
        let count = Int(try reader.u32())
        guard count > 0, reader.canHold(sections: [(count, 8)]) else { throw ModelPreviewPayloadError.malformed }
        guard count <= maxMorphTargets else { throw ModelPreviewPayloadError.limitExceeded }
        let weights = try reader.floatArray(count: count)
        var targets: [MorphTarget] = []
        targets.reserveCapacity(count)
        for _ in 0 ..< count {
            let flags = try reader.u32()
            guard flags & ~3 == 0 else { throw ModelPreviewPayloadError.malformed }
            let positions = flags & 1 != 0 ? try reader.floatArray(count: vertexCount * 3) : []
            let normals = flags & 2 != 0 ? try reader.floatArray(count: vertexCount * 3) : []
            targets.append(MorphTarget(positions: positions, normals: normals))
        }
        return (targets, weights)
    }

    static func write(_ clips: [MorphClip], to writer: inout ModelPreviewWriter) {
        writer.u32(UInt32(clips.count))
        for clip in clips {
            writer.string(clip.name)
            writer.floats([clip.duration])
            writer.u32(UInt32(clip.tracks.count))
            for track in clip.tracks {
                writer.u32(track.meshIndex)
                writer.u32(UInt32(track.times.count))
                writer.floats(track.times)
                writer.floats(track.weights)
            }
        }
    }

    static func readMorphClips(_ reader: inout ModelPreviewReader, meshes: [Mesh], limits: ModelPreviewLimits) throws -> [MorphClip] {
        let count = Int(try reader.u32())
        guard count <= limits.maxAnimationClips else { throw ModelPreviewPayloadError.limitExceeded }
        var clips: [MorphClip] = []
        for _ in 0 ..< count {
            let name = try reader.string(maxBytes: limits.maxNameBytes)
            let duration = try reader.floats(count: 1)[0]
            let trackCount = Int(try reader.u32())
            guard trackCount <= meshes.count else { throw ModelPreviewPayloadError.malformed }
            var tracks: [MorphTrack] = []
            for _ in 0 ..< trackCount {
                let mesh = try reader.u32(), keys = Int(try reader.u32())
                guard mesh < UInt32(clamping: meshes.count) else { throw ModelPreviewPayloadError.malformed }
                guard keys <= limits.maxKeyframesPerTrack else { throw ModelPreviewPayloadError.limitExceeded }
                let targets = meshes[Int(mesh)].morphTargets.count
                guard targets > 0, reader.canHold(sections: [(keys, 4), (keys, 4 * targets)]) else { throw ModelPreviewPayloadError.malformed }
                let times = try reader.floatArray(count: keys)
                tracks.append(MorphTrack(meshIndex: mesh, times: times, weights: try reader.floatArray(count: keys * targets)))
            }
            clips.append(MorphClip(name: name, duration: duration, tracks: tracks))
        }
        return clips
    }
}
