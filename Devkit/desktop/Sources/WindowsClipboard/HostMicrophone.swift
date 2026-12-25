#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformServices
import PlatformWindows

struct MicrophoneLine {
    var open: (UInt32, String) -> LoomMicrophone = { id, endpoint in loom_microphone_open(id, endpoint) { HostMicrophone.ready($0) } }
    var read: (UInt32, inout [Int16]) -> LoomRecorded = { id, samples in loom_microphone_copy(id, &samples, samples.count) }
    var close: (UInt32) -> Void = { loom_microphone_close($0) }
}

final class HostMicrophone: WindowsMicrophoneHost {
    private static let lock = NSLock()
    private(set) static var lastID: UInt32 = 0
    private(set) static var listeners: [UInt32: () -> Void] = [:]
    private let line: MicrophoneLine

    init(line: MicrophoneLine = MicrophoneLine()) { self.line = line }

    static func ready(_ id: UInt32) { lock.withLock { listeners[id] }?() }

    fileprivate static func forget(_ id: UInt32) { _ = lock.withLock { listeners.removeValue(forKey: id) } }

    func open(endpoint: String?, ready: @escaping () -> Void) -> Result<WindowsMicrophoneSource, WindowsMicrophoneFailure> {
        let id: UInt32 = Self.lock.withLock {
            repeat { Self.lastID &+= 1 } while Self.listeners[Self.lastID] != nil
            Self.listeners[Self.lastID] = ready
            return Self.lastID
        }
        let opened = line.open(id, endpoint ?? "")
        guard opened.end == 0 else {
            Self.forget(id)
            return .failure(WindowsMicrophoneFailure(WindowsMicrophoneEnd(rawValue: opened.end) ?? .unavailable))
        }
        return .success(HostMicrophoneSource(id, sampleRate: Int(opened.rate), line: line))
    }
}

private final class HostMicrophoneSource: WindowsMicrophoneSource {
    let sampleRate: Int
    private let id: UInt32
    private let line: MicrophoneLine
    private var samples = [Int16](repeating: 0, count: 4_800)
    private var pending: WindowsMicrophoneReply?

    init(_ id: UInt32, sampleRate: Int, line: MicrophoneLine) { (self.id, self.sampleRate, self.line) = (id, sampleRate, line) }

    func read() -> WindowsMicrophoneReply {
        if let reply = pending {
            pending = nil
            return reply
        }
        let recorded = line.read(id, &samples)
        if recorded.end != 0 { return .ended(WindowsMicrophoneEnd(rawValue: recorded.end) ?? .lost) }
        let sound = samples.prefix(Int(recorded.count)).flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] }
        guard recorded.moved else { return sound.isEmpty ? .nothing : .sound(sound) }
        pending = sound.isEmpty ? nil : .sound(sound)
        return .routeChanged
    }

    func close() {
        line.close(id)
        HostMicrophone.forget(id)
    }
}
#endif
