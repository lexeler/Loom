import Foundation
import LoomAudioPayload
import LoomCore

public final class LoomAudioClip {
    static let outputRate = 48000.0

    enum Storage {
        case floats([Float])
        case pcm(LoomAudioPCM)
    }

    public let name: String
    public let channels: Int
    public let sourceFrames: Int
    public let sourceRate: Int
    let storage: Storage

    public var frames: Int { Int((Double(sourceFrames) * Self.outputRate / Double(sourceRate)).rounded()) }
    public var duration: Double { Double(sourceFrames) / Double(sourceRate) }

    public var byteCost: Int {
        switch storage {
        case let .floats(samples): return samples.count * 4
        case let .pcm(pcm): return pcm.byteCount
        }
    }

    public var ownedByteCost: Int {
        if case let .floats(samples) = storage { return samples.count * 4 }
        return 0
    }

    public var referencedByteCost: Int { byteCost - ownedByteCost }

    init(name: String, samples: [Float], channels: Int, sourceRate: Int) {
        self.name = name
        self.channels = channels
        self.sourceFrames = samples.count / channels
        self.sourceRate = sourceRate
        self.storage = .floats(samples)
    }

    init(name: String, pcm: LoomAudioPCM) {
        self.name = name
        self.channels = pcm.channels
        self.sourceFrames = pcm.frames
        self.sourceRate = pcm.sampleRate
        self.storage = .pcm(pcm)
    }

    public convenience init(name: String, payload: LoomAudioPayload) throws {
        let (sampleCount, overflow) = payload.frames.multipliedReportingOverflow(by: payload.channels)
        guard (1...2).contains(payload.channels), payload.frames > 0, payload.frames <= Int(UInt32.max), payload.sampleRate > 0,
              !overflow, payload.samples.count == sampleCount,
              Double(payload.frames) * Self.outputRate / Double(payload.sampleRate) <= Double(UInt32.max - 4096) else {
            throw LoomAudioPayloadError.badFormat
        }
        self.init(name: name, samples: payload.samples, channels: payload.channels, sourceRate: payload.sampleRate)
    }

    public convenience init(name: String, wave: Data, limits: LoomAudioLimits) throws {
        try self.init(name: name, payload: LoomAudioPayload.decodeWave(wave, limits: limits))
    }

    public convenience init(name: String, file: Data, limits: LoomAudioLimits) throws {
        try self.init(name: name, payload: LoomAudioPayload.decodeFile(file, limits: limits))
    }

    public convenience init(name: String, data: Data, limits: LoomAudioLimits) throws {
        let pcm = try LoomAudioPayload.pcm(data, limits: limits)
        guard (1...2).contains(pcm.channels) else { throw LoomAudioPayloadError.badFormat }
        self.init(name: name, pcm: pcm)
    }

    public static func mono(name: String, samples: [Float]) -> LoomAudioClip {
        LoomAudioClip(name: name, samples: samples.isEmpty ? [0] : samples, channels: 1, sourceRate: Int(outputRate))
    }

    public static func stereo(name: String, left: [Float], right: [Float]) -> LoomAudioClip {
        let count = min(left.count, right.count)
        guard count > 0 else { return LoomAudioClip(name: name, samples: [0, 0], channels: 2, sourceRate: Int(outputRate)) }
        return LoomAudioClip(name: name, samples: Array(left.prefix(count)) + Array(right.prefix(count)), channels: 2, sourceRate: Int(outputRate))
    }

    func read(channel: Int, from frame: Int, count: Int, into output: inout [Float], at offset: Int) {
        switch storage {
        case let .floats(samples):
            guard channel >= 0, channel < channels, frame >= 0, count > 0, frame <= sourceFrames - count,
                  offset >= 0, offset <= output.count - count else { return }
            let base = channel * sourceFrames + frame
            output.replaceSubrange(offset..<(offset + count), with: samples[base..<(base + count)])
        case let .pcm(pcm):
            pcm.read(channel: channel, from: frame, count: count, into: &output, at: offset)
        }
    }

    public func samples(channel: Int) -> [Float] {
        var out = [Float](repeating: 0, count: sourceFrames)
        read(channel: channel, from: 0, count: sourceFrames, into: &out, at: 0)
        return out
    }

    public func peak() -> Float {
        var p: Float = 0
        let step = 4096
        var scratch = [Float](repeating: 0, count: step)
        for c in 0..<channels {
            var frame = 0
            while frame < sourceFrames {
                let n = min(step, sourceFrames - frame)
                read(channel: c, from: frame, count: n, into: &scratch, at: 0)
                for i in 0..<n { p = max(p, abs(scratch[i])) }
                frame += n
            }
        }
        return p
    }
}

public enum LoomAudioLibrary {
    struct Key: Hashable {
        let scope: String
        let name: String
    }

    private static var registered: [String: LoomAudioClip] = [:]
    private static var registeredPayloads: [String: Data] = [:]
    private static var cache: [Key: LoomAudioClip] = [:]
    private static var order: [Key] = []
    private static var cachedBytes = 0
    private static var referencedBytes = 0
    private static var scopeHolds: [String: Int] = [:]
    static let maxCachedBytes = 24 << 20
    static let maxReferencedBytes = 128 << 20
    static let syncBuildBytes = 384 << 10
    static let persistentScopes: Set<String> = ["builtin", "app"]
    private static var pending: [Key: [(LoomAudioClip?) -> Void]] = [:]
    static let buildQueue = DispatchQueue(label: "loom.audio.build", qos: .userInitiated)

    public static func limits(for trust: LoomTrust) -> LoomAudioLimits {
        switch trust {
        case .untrusted: return .untrusted
        case .user: return .plugin
        case .app: return .standard
        }
    }

    public static func register(name: String, clip: LoomAudioClip) {
        registered[name] = clip
    }

    public static func registerPayload(name: String, data: Data) {
        registeredPayloads[name] = data
        registered[name] = nil
    }

    public static func unregister(name: String) {
        registered[name] = nil
        registeredPayloads[name] = nil
    }

    public static func registeredClip(_ name: String) -> LoomAudioClip? {
        if let c = registered[name] { return c }
        guard let data = registeredPayloads[name], let clip = try? LoomAudioClip(name: name, data: data, limits: .standard) else { return nil }
        registered[name] = clip
        return clip
    }

    public static func hasRegistered(_ name: String) -> Bool {
        registered[name] != nil || registeredPayloads[name] != nil
    }

    public static var cachedByteCount: Int { cachedBytes }

    public static var cachedReferencedByteCount: Int { referencedBytes }

    public static var cachedClipCount: Int { cache.count }

    public static func clearCache() {
        cache.removeAll()
        order.removeAll()
        cachedBytes = 0
        referencedBytes = 0
    }

    public static func hold(scope: String) {
        scopeHolds[scope, default: 0] += 1
    }

    public static func release(scope: String) {
        guard let n = scopeHolds[scope] else { return }
        if n > 1 {
            scopeHolds[scope] = n - 1
            return
        }
        scopeHolds[scope] = nil
        evict(scope: scope)
    }

    public static func evict(scope: String) {
        guard cache.keys.contains(where: { $0.scope == scope }) else { return }
        order.removeAll { $0.scope == scope }
        for key in Array(cache.keys) where key.scope == scope {
            if let removed = cache.removeValue(forKey: key) { forget(removed) }
        }
    }

    static func cached(scope: String, name: String) -> LoomAudioClip? {
        cache[Key(scope: scope, name: name)]
    }

    static func load(scope: String, name: String, data: Data, limits: LoomAudioLimits, completion: @escaping (LoomAudioClip?) -> Void) {
        build(scope: scope, name: name, make: { try? LoomAudioClip(name: name, data: data, limits: limits) },
              async: data.count > syncBuildBytes, completion: completion)
    }

    static func build(scope: String, name: String, make: @escaping () -> LoomAudioClip?, async: Bool, completion: @escaping (LoomAudioClip?) -> Void) {
        let key = Key(scope: scope, name: name)
        if let c = cache[key] {
            completion(c)
            return
        }
        if !async {
            let clip = make()
            if let clip { store(key, clip) }
            completion(clip)
            return
        }
        if pending[key] != nil {
            pending[key]!.append(completion)
            return
        }
        pending[key] = [completion]
        buildQueue.async {
            let clip = make()
            LoomAudioTimers.shared.main {
                if let clip { store(key, clip) }
                let waiting = pending.removeValue(forKey: key) ?? []
                for w in waiting { w(clip) }
            }
        }
    }

    private static func forget(_ clip: LoomAudioClip) {
        cachedBytes = max(0, cachedBytes - clip.ownedByteCost)
        referencedBytes = max(0, referencedBytes - clip.referencedByteCost)
    }

    private static func store(_ key: Key, _ clip: LoomAudioClip) {
        guard persistentScopes.contains(key.scope) || scopeHolds[key.scope] != nil else { return }
        let owned = clip.ownedByteCost, referenced = clip.referencedByteCost
        guard owned <= maxCachedBytes, referenced <= maxReferencedBytes else { return }
        while cachedBytes + owned > maxCachedBytes || referencedBytes + referenced > maxReferencedBytes, !order.isEmpty {
            let old = order.removeFirst()
            if let removed = cache.removeValue(forKey: old) { forget(removed) }
        }
        if let replaced = cache[key] {
            forget(replaced)
            order.removeAll { $0 == key }
        }
        cache[key] = clip
        order.append(key)
        cachedBytes += owned
        referencedBytes += referenced
    }
}
