import Foundation
import LoomSIMD
import LoomModelPayload

enum GLTFInterpolation {
    case linear
    case step
    case cubic
}

enum GLTFPath: Int {
    case translation = 0
    case rotation = 1
    case scale = 2
}

struct GLTFChannelDef {
    let node: Int
    let path: GLTFPath
    let sampler: Int
}

struct GLTFSamplerDef {
    let input: Int
    let output: Int
    let interpolation: GLTFInterpolation

    struct Clock: Hashable {
        let input: Int
        let interpolation: GLTFInterpolation
    }

    var clock: Clock { Clock(input: input, interpolation: interpolation) }
}

struct GLTFSamplerData {
    let times: [Float]
    let values: [Float]
    let interpolation: GLTFInterpolation
    let comps: Int
}

struct GLTFAnimationDef {
    let name: String
    let samplers: [GLTFSamplerDef]
    let channels: [GLTFChannelDef]
    let weights: [Int: Int]
}

struct GLTFAnimationSet {
    let store: GLTFStore
    let options: GLTFImportOptions
    var animations: [GLTFAnimationDef] = []
    var animatedNodes = Set<Int>()
    var morphedNodes = Set<Int>()

    init(json: JObject, nodeCount: Int, store: GLTFStore, options: GLTFImportOptions) throws {
        self.store = store
        self.options = options
        let list = try J.list(json, "animations", max: options.maxAnimations * 4, what: "animations")
        var channelTotal = 0
        for (ai, a) in list.enumerated() {
            let samplerList = try J.list(a, "samplers", max: options.maxChannels, what: "animation samplers")
            var samplers: [GLTFSamplerDef] = []
            samplers.reserveCapacity(samplerList.count)
            for (si, s) in samplerList.enumerated() {
                var what: String { "animation \(ai) sampler \(si)" }
                let input = try J.requiredIndex(s, "input", below: store.accessors.count, what: what)
                let output = try J.requiredIndex(s, "output", below: store.accessors.count, what: what)
                let interpolation: GLTFInterpolation
                switch J.string(s["interpolation"]) ?? "LINEAR" {
                case "LINEAR": interpolation = .linear
                case "STEP": interpolation = .step
                case "CUBICSPLINE": interpolation = .cubic
                default: throw GLTFError.malformed("\(what) interpolation is invalid")
                }
                samplers.append(GLTFSamplerDef(input: input, output: output, interpolation: interpolation))
            }
            let channelList = try J.list(a, "channels", max: options.maxChannels, what: "animation channels")
            channelTotal += channelList.count
            guard channelTotal <= options.maxChannels else { throw GLTFError.limitExceeded("more than \(options.maxChannels) animation channels") }
            var channels: [GLTFChannelDef] = []
            channels.reserveCapacity(channelList.count)
            var weights: [Int: Int] = [:]
            for (ci, c) in channelList.enumerated() {
                var what: String { "animation \(ai) channel \(ci)" }
                let sampler = try J.requiredIndex(c, "sampler", below: samplers.count, what: what)
                guard let target = J.object(c["target"]) else { throw GLTFError.malformed("\(what) has no target") }
                guard let node = try J.optionalIndex(target, "node", below: nodeCount, what: what) else { continue }
                let path: GLTFPath
                switch J.string(target["path"]) {
                case "translation": path = .translation
                case "rotation": path = .rotation
                case "scale": path = .scale
                case "weights":
                    weights[node] = sampler
                    morphedNodes.insert(node)
                    continue
                default: throw GLTFError.malformed("\(what) path is invalid")
                }
                channels.append(GLTFChannelDef(node: node, path: path, sampler: sampler))
                animatedNodes.insert(node)
            }
            animations.append(GLTFAnimationDef(name: GLTFNames.sanitize(J.string(a["name"]), fallback: "animation\(ai)", maxBytes: options.limits.maxNameBytes), samplers: samplers, channels: channels, weights: weights))
        }
    }

    func keyTimes(_ def: GLTFSamplerDef, what: @autoclosure () -> String) throws -> [Float] {
        guard store.element(def.input) == .scalar else { throw GLTFError.malformed("\(what()) input is not scalar") }
        let times = try store.floats(def.input, [.scalar], what: "\(what()) input")
        var prev: Float = 0
        for t in times {
            guard t >= prev else { throw GLTFError.malformed("\(what()) times are negative or decreasing") }
            prev = t
        }
        guard times.count <= options.limits.maxKeyframesPerTrack * 4 else { throw GLTFError.limitExceeded("\(what()) has too many keyframes") }
        return times
    }

    private func data(_ def: GLTFSamplerDef, path: GLTFPath, what: @autoclosure () -> String) throws -> GLTFSamplerData {
        let times = try keyTimes(def, what: what())
        let comps = path == .rotation ? 4 : 3
        let values = try store.floats(def.output, path == .rotation ? [.vec4] : [.vec3], what: "\(what()) output")
        let expected = times.count * comps * (def.interpolation == .cubic ? 3 : 1)
        guard values.count == expected else { throw GLTFError.malformed("\(what()) output count does not match its input") }
        return GLTFSamplerData(times: times, values: values, interpolation: def.interpolation, comps: comps)
    }

    func uniqueName(_ raw: String, index: Int, taken: inout Set<String>) -> String {
        var name = raw
        var suffix = 2
        while taken.contains(name) {
            name = GLTFNames.sanitize(raw, fallback: "animation\(index)", maxBytes: max(1, options.limits.maxNameBytes - 8)) + "_\(suffix)"
            suffix += 1
        }
        taken.insert(name)
        return name
    }

    func clips(nodeJoints: [[Int]], clipNames: inout [Int: String]) throws -> [ModelPreviewPayload.AnimationClip] {
        let limits = options.limits
        var clips: [ModelPreviewPayload.AnimationClip] = []
        var names = Set<String>()
        var totalKeys = 0
        for (ai, anim) in animations.enumerated() {
            var byNode: [Int: [GLTFChannelDef?]] = [:]
            for c in anim.channels where c.node < nodeJoints.count && !nodeJoints[c.node].isEmpty {
                var slots = byNode[c.node] ?? [nil, nil, nil]
                slots[c.path.rawValue] = c
                byNode[c.node] = slots
            }
            guard !byNode.isEmpty else { continue }
            var cache: [Int: GLTFSamplerData] = [:]
            var tracks: [ModelPreviewPayload.AnimationTrack] = []
            var duration: Float = 0
            var sampledTracks: [[Int?]: Int] = [:]
            var mergedTimes: [[GLTFSamplerDef.Clock]: [Float]] = [:]
            func append(_ track: ModelPreviewPayload.AnimationTrack, for node: Int) throws {
                for joint in nodeJoints[node] {
                    totalKeys += track.times.count
                    guard totalKeys <= limits.maxTotalKeyframes else { throw GLTFError.limitExceeded("more than \(limits.maxTotalKeyframes) keyframes") }
                    var copy = track
                    copy.jointIndex = UInt32(joint)
                    tracks.append(copy)
                }
            }
            for node in byNode.keys.sorted() {
                let slots = byNode[node]!
                let key = slots.map { $0?.sampler }
                if let existing = sampledTracks[key] {
                    try append(tracks[existing], for: node)
                    continue
                }
                var samplers: [GLTFSamplerData?] = [nil, nil, nil]
                for p in 0 ..< 3 {
                    guard let c = slots[p] else { continue }
                    let key = c.sampler * 3 + p
                    if let d = cache[key] {
                        samplers[p] = d
                    } else {
                        let d = try data(anim.samplers[c.sampler], path: GLTFPath(rawValue: p)!, what: "animation \(ai) sampler \(c.sampler)")
                        cache[key] = d
                        samplers[p] = d
                    }
                }
                let present = samplers.compactMap { $0 }
                let clocks = slots.compactMap { $0.map { anim.samplers[$0.sampler].clock } }
                let merged = mergedTimes[clocks] ?? GLTFAnimationSet.mergedTimes(present)
                if merged.count <= limits.maxKeyframesPerTrack { mergedTimes[clocks] = merged }
                let times = GLTFAnimationSet.trackTimes(merged, samplers: present, maxKeys: limits.maxKeyframesPerTrack)
                guard !times.isEmpty else { continue }
                duration = max(duration, times[times.count - 1])
                let translations = samplers[0].map { GLTFAnimationSet.sampled($0, at: times) } ?? []
                let rotations = samplers[1].map { GLTFAnimationSet.sampled($0, at: times) } ?? []
                let scales = samplers[2].map { GLTFAnimationSet.sampled($0, at: times) } ?? []
                sampledTracks[key] = tracks.count
                try append(ModelPreviewPayload.AnimationTrack(jointIndex: UInt32(nodeJoints[node][0]), times: times, translations: translations, rotations: rotations, scales: scales), for: node)
            }
            guard !tracks.isEmpty else { continue }
            guard duration <= limits.maxAnimationDuration else { throw GLTFError.limitExceeded("animation \(ai) is longer than \(limits.maxAnimationDuration) s") }
            let name = uniqueName(anim.name, index: ai, taken: &names)
            clipNames[ai] = name
            tracks.sort { $0.jointIndex < $1.jointIndex }
            clips.append(ModelPreviewPayload.AnimationClip(name: name, duration: duration, tracks: tracks))
            guard clips.count <= limits.maxAnimationClips else { throw GLTFError.limitExceeded("more than \(limits.maxAnimationClips) animations") }
        }
        return clips
    }

    static func unionTimes(_ samplers: [GLTFSamplerData], maxKeys: Int) -> [Float] {
        trackTimes(mergedTimes(samplers), samplers: samplers, maxKeys: maxKeys)
    }

    private static func mergedTimes(_ samplers: [GLTFSamplerData]) -> [Float] {
        var ts: [Float] = []
        var stepTimes: Set<Float> = []
        for s in samplers {
            ts.append(contentsOf: s.times)
            if s.interpolation == .step, s.times.count > 1 {
                for k in 1 ..< s.times.count {
                    let gap = s.times[k] - s.times[k - 1]
                    guard gap > 0 else { continue }
                    let stepTime = s.times[k]
                    ts.append(min(stepTime.nextDown, stepTime - min(1e-4, gap * 0.5)))
                    if stepTime - s.times[0] > 1e-6 { stepTimes.insert(stepTime) }
                }
            }
        }
        guard !ts.isEmpty else { return [] }
        ts.sort()
        var unique: [Float] = []
        unique.reserveCapacity(ts.count)
        var clusterStart = ts[0]
        for t in ts {
            if unique.isEmpty || t - clusterStart > 1e-6 {
                unique.append(t)
                clusterStart = t
            } else if stepTimes.contains(t) {
                unique[unique.count - 1] = t
            }
        }
        return unique
    }

    private static func trackTimes(_ merged: [Float], samplers: [GLTFSamplerData], maxKeys: Int) -> [Float] {
        var unique = merged
        let cubics = samplers.filter { $0.interpolation == .cubic }
        if !cubics.isEmpty && unique.count > 1 {
            var dense: [Float] = []
            dense.reserveCapacity(unique.count * 2)
            var lowerKeys = [Int](repeating: 0, count: cubics.count)
            for i in 0 ..< unique.count - 1 {
                let start = unique[i], end = unique[i + 1]
                var pieces = 2
                for (c, s) in cubics.enumerated() {
                    pieces = max(pieces, cubicPieces(s, from: start, to: end, lowerKey: &lowerKeys[c]))
                }
                for piece in 0 ..< pieces {
                    dense.append(start + (end - start) * (Float(piece) / Float(pieces)))
                }
            }
            dense.append(unique[unique.count - 1])
            unique = dense
        }
        if unique.count > maxKeys, maxKeys >= 2 {
            let lo = unique[0], hi = unique[unique.count - 1]
            unique = (0 ..< maxKeys).map { lo + (hi - lo) * Float($0) / Float(maxKeys - 1) }
        }
        return unique
    }

    private static func cubicPieces(_ s: GLTFSamplerData, from start: Float, to end: Float, lowerKey: inout Int) -> Int {
        let middle = start + (end - start) * 0.5
        while lowerKey + 1 < s.times.count && s.times[lowerKey + 1] <= middle { lowerKey += 1 }
        guard lowerKey + 1 < s.times.count, s.times[lowerKey] <= middle else { return 1 }
        let span = s.times[lowerKey + 1] - s.times[lowerKey]
        let entry = lowerKey * 3 * s.comps
        var bend: Float = 0
        var reach: Float = 0
        for c in 0 ..< s.comps {
            let from = s.values[entry + s.comps + c], to = s.values[entry + 4 * s.comps + c]
            let leaving = span * s.values[entry + 2 * s.comps + c], arriving = span * s.values[entry + 3 * s.comps + c]
            let move = to - from
            bend = max(max(bend, abs(6 * move - 4 * leaving - 2 * arriving)), abs(6 * move - 2 * leaving - 4 * arriving))
            reach = max(max(max(reach, abs(move)), abs(leaving)), abs(arriving))
        }
        guard reach > 0, bend.isFinite, reach.isFinite else { return 1 }
        let maxDeviation: Float = 0.01
        let share = min(1, (end - start) / span)
        return Int((share * (bend / (8 * maxDeviation * reach)).squareRoot()).rounded(.up))
    }

    private static func sampled(_ s: GLTFSamplerData, at times: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: times.count * s.comps)
        var place = 0
        var lowerKey = 0
        for t in times {
            var v = sampleAscending(s, at: t, lowerKey: &lowerKey)
            if s.comps == 4 {
                v = GLTFMath.normalized(v)
                out[place + 3] = v.w
            }
            out[place] = v.x
            out[place + 1] = v.y
            out[place + 2] = v.z
            place += s.comps
        }
        return out
    }

    private static func sampleAscending(_ s: GLTFSamplerData, at t: Float, lowerKey: inout Int) -> GF4 {
        let n = s.times.count
        let c = s.comps
        let cubic = s.interpolation == .cubic
        @inline(__always) func value(_ k: Int) -> GF4 {
            let b = (cubic ? k * 3 + 1 : k) * c
            return GF4(s.values[b], s.values[b + 1], s.values[b + 2], c == 4 ? s.values[b + 3] : 0)
        }
        @inline(__always) func tangent(_ k: Int, out: Bool) -> GF4 {
            let b = (k * 3 + (out ? 2 : 0)) * c
            return GF4(s.values[b], s.values[b + 1], s.values[b + 2], c == 4 ? s.values[b + 3] : 0)
        }
        if n == 1 || t <= s.times[0] { return value(0) }
        if t >= s.times[n - 1] { return value(n - 1) }
        var lo = lowerKey
        var hi = lo + 1
        if s.times[hi] <= t {
            lo = hi
            hi = lo + 1
            if s.times[hi] <= t {
                hi = n - 1
                while lo + 1 < hi {
                    let mid = (lo + hi) >> 1
                    if s.times[mid] <= t { lo = mid } else { hi = mid }
                }
            }
        }
        lowerKey = lo
        let span = s.times[hi] - s.times[lo]
        let u = span > 1e-9 ? min(1, max(0, (t - s.times[lo]) / span)) : 0
        switch s.interpolation {
        case .step:
            return value(lo)
        case .linear:
            if c == 4 {
                var b = value(hi)
                let a = value(lo)
                if simd_dot(a, b) < 0 { b = -b }
                return simd_slerp(simd_quatf(vector: GLTFMath.normalized(a)), simd_quatf(vector: GLTFMath.normalized(b)), u).vector
            }
            return simd_mix(value(lo), value(hi), GF4(repeating: u))
        case .cubic:
            let u2 = u * u, u3 = u2 * u
            let h00 = 2 * u3 - 3 * u2 + 1
            let h10 = u3 - 2 * u2 + u
            let h01 = -2 * u3 + 3 * u2
            let h11 = u3 - u2
            return h00 * value(lo) + h10 * span * tangent(lo, out: true) + h01 * value(hi) + h11 * span * tangent(hi, out: false)
        }
    }
}
