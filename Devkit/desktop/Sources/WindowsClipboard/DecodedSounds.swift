#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import LoomAudioPayload

final class DecodedSounds {
    static let shared = DecodedSounds()
    static let maxKeptBytes = 10 * 48000 * 8

    struct Outcome {
        let file: Data
        let repeating: Bool
        let sound: LoomAudioPayload?
        var byteCount: Int { file.count + (sound?.byteCount ?? 0) }
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "loom.sounds", qos: .userInitiated)
    private let decode: (Data, Bool) -> LoomAudioPayload?
    private var kept: [Outcome] = []

    init(decode: @escaping (Data, Bool) -> LoomAudioPayload? = DecodedSounds.decode) { self.decode = decode }

    var keptBytes: Int { lock.withLock { kept.reduce(0) { $0 + $1.byteCount } } }

    static func limits(_ container: LoomAudioContainer?, repeating: Bool) -> LoomAudioLimits {
        let (bytes, seconds) = switch container {
        case _ where repeating, .caf: (16 << 20, 180.0)
        case .wav: (4 << 20, 10.0)
        default: (512 << 10, 10.0)
        }
        return LoomAudioLimits(maxFileBytes: bytes, maxSeconds: seconds, maxPayloadBytes: Int(seconds) * 48000 * 8 + LoomAudioPayload.headerSize)
    }

    static func decode(_ file: Data, repeating: Bool) -> LoomAudioPayload? { try? LoomAudioPayload.decodeFile(file, limits: limits(.sniff(file), repeating: repeating)) }

    func load(_ file: Data, repeating: Bool, isWanted: @escaping () -> Bool, then use: @escaping (LoomAudioPayload?) -> Void) {
        if let known = find(file, repeating) { return use(known.sound) }
        queue.async { [self] in
            guard isWanted() else { return }
            if let known = find(file, repeating) { return use(known.sound) }
            let outcome = Outcome(file: file, repeating: repeating, sound: decode(file, repeating))
            keep(outcome)
            use(outcome.sound)
        }
    }

    private func find(_ file: Data, _ repeating: Bool) -> Outcome? {
        lock.withLock {
            guard let index = kept.firstIndex(where: { $0.repeating == repeating && $0.file == file }) else { return nil }
            let outcome = kept.remove(at: index)
            kept.append(outcome)
            return outcome
        }
    }

    private func keep(_ outcome: Outcome) {
        guard outcome.byteCount <= Self.maxKeptBytes else { return }
        lock.withLock {
            kept.append(outcome)
            var total = kept.reduce(0) { $0 + $1.byteCount }
            while total > Self.maxKeptBytes { total -= kept.removeFirst().byteCount }
        }
    }
}
#endif
