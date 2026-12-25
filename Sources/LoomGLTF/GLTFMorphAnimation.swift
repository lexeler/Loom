import LoomModelPayload

extension GLTFSamplerData {
    func resampled(at ascending: [Float]) -> [Float] {
        var out: [Float] = []
        guard let first = times.first, let last = times.last else { return out }
        out.reserveCapacity(ascending.count * comps)
        let cubic = interpolation == .cubic
        func append(key: Int) {
            let from = (cubic ? key * 3 + 1 : key) * comps
            out.append(contentsOf: values[from ..< from + comps])
        }
        var lo = 0
        for t in ascending {
            if t <= first { append(key: 0); continue }
            if t >= last { append(key: times.count - 1); continue }
            while times[lo + 1] <= t { lo += 1 }
            let span = times[lo + 1] - times[lo]
            let u = span > 1e-9 ? min(1, max(0, (t - times[lo]) / span)) : 0
            switch interpolation {
            case .step:
                append(key: lo)
            case .linear:
                let a = lo * comps, b = a + comps
                for c in 0 ..< comps { out.append(values[a + c] + (values[b + c] - values[a + c]) * u) }
            case .cubic:
                let u2 = u * u, u3 = u2 * u
                let h00 = 2 * u3 - 3 * u2 + 1, h10 = (u3 - 2 * u2 + u) * span
                let h01 = 3 * u2 - 2 * u3, h11 = (u3 - u2) * span
                let value = (lo * 3 + 1) * comps
                let leaving = value + comps, arriving = leaving + comps, next = arriving + comps
                for c in 0 ..< comps {
                    out.append(h00 * values[value + c] + h10 * values[leaving + c] + h01 * values[next + c] + h11 * values[arriving + c])
                }
            }
        }
        return out
    }
}

extension GLTFAnimationSet {
    private func weights(_ def: GLTFSamplerDef, targets: Int, what: String) throws -> GLTFSamplerData {
        let times = try keyTimes(def, what: what)
        let values = try store.floats(def.output, [.scalar], what: "\(what) output")
        guard values.count == times.count * targets * (def.interpolation == .cubic ? 3 : 1) else { throw GLTFError.malformed("\(what) output count does not match its input and morph targets") }
        return GLTFSamplerData(times: times, values: values, interpolation: def.interpolation, comps: targets)
    }

    func morphClips(_ bindings: [Int: GLTFMorphBinding], names jointNames: [Int: String], room: inout Int) throws -> [ModelPreviewPayload.MorphClip] {
        let limits = options.limits
        var clips: [ModelPreviewPayload.MorphClip] = []
        var taken = Set(jointNames.values)
        var totalKeys = 0
        for (ai, anim) in animations.enumerated() {
            var tracks: [ModelPreviewPayload.MorphTrack] = []
            var duration: Float = 0
            for node in anim.weights.keys.sorted() {
                guard let sampler = anim.weights[node], let binding = bindings[node] else { continue }
                let what = "animation \(ai) sampler \(sampler)"
                let data = try weights(anim.samplers[sampler], targets: binding.targets, what: what)
                let times = GLTFAnimationSet.unionTimes([data], maxKeys: limits.maxKeyframesPerTrack)
                guard let last = times.last else { continue }
                duration = max(duration, last)
                let (keys, overflow) = times.count.multipliedReportingOverflow(by: binding.meshes.count)
                guard !overflow, keys <= limits.maxTotalKeyframes - totalKeys else { throw GLTFError.limitExceeded("more than \(limits.maxTotalKeyframes) morph keyframes") }
                totalKeys += keys
                try GLTFMorphLimits.spend(times.count * (binding.targets + 1), copies: binding.meshes.count, from: &room)
                let samples = data.resampled(at: times)
                try GLTFMorphLimits.check(samples, what: what)
                for mesh in binding.meshes { tracks.append(.init(meshIndex: mesh, times: times, weights: samples)) }
            }
            guard !tracks.isEmpty else { continue }
            guard duration <= limits.maxAnimationDuration else { throw GLTFError.limitExceeded("animation \(ai) is longer than \(limits.maxAnimationDuration) s") }
            guard clips.count < limits.maxAnimationClips else { throw GLTFError.limitExceeded("more than \(limits.maxAnimationClips) animations") }
            let name = jointNames[ai] ?? uniqueName(anim.name, index: ai, taken: &taken)
            tracks.sort { $0.meshIndex < $1.meshIndex }
            clips.append(.init(name: name, duration: duration, tracks: tracks))
        }
        return clips
    }
}
