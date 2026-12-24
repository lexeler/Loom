#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformWindows

final class HostSpeech: WindowsSpeechHost {
    private static let lock = NSRecursiveLock()
    private static var installed: [(token: String, attributes: [String: String])] = []
    private static var name: String?
    private static var lastID: UInt32 = 0
    private static var receivers: [UInt32: (WindowsSpeechEvent) -> Void] = [:]

    func engines() -> [WindowsSpeechEngine] {
        Self.lock.withLock {
            Self.installed = []
            loom_speech_engines { HostSpeech.add(String(cString: $0), String(cString: $1), String(cString: $2)) }
            return Self.installed.map { WindowsSpeechEngine(token: $0.token, attributes: $0.attributes) }
        }
    }

    func localeName(_ language: UInt32) -> String? {
        Self.lock.withLock {
            Self.name = nil
            loom_speech_locale(language) { HostSpeech.name = String(cString: $0) }
            return Self.name
        }
    }

    func open(_ engine: WindowsSpeechEngine, sampleRate: UInt32, receive: @escaping (WindowsSpeechEvent) -> Void) -> WindowsSpeechStream? {
        let id = Self.lock.withLock { () -> UInt32 in
            Self.lastID &+= 1
            Self.receivers[Self.lastID] = receive
            return Self.lastID
        }
        let stream = HostSpeechStream(id)
        let opened = loom_speech_open(id, engine.token, sampleRate) { id, kind, status, text in
            HostSpeech.receive(id, WindowsSpeechEvent(kind: UInt16(truncatingIfNeeded: kind), text: String(cString: text), status: status))
        }
        return opened ? stream : nil
    }

    fileprivate static func close(_ id: UInt32) {
        lock.withLock { receivers[id] = nil }
        loom_speech_close(id)
    }

    private static func add(_ token: String, _ name: String, _ value: String) {
        if installed.last?.token != token { installed.append((token, [:])) }
        installed[installed.count - 1].attributes[name] = value
    }

    private static func receive(_ id: UInt32, _ event: WindowsSpeechEvent) {
        lock.withLock { receivers[id]?(event) }
    }
}

private final class HostSpeechStream: WindowsSpeechStream {
    private let id: UInt32

    init(_ id: UInt32) { self.id = id }

    deinit { close() }

    func write(_ samples: [Int16]) { loom_speech_samples(id, samples, samples.count) }

    func finish() { loom_speech_finish(id) }

    func close() { HostSpeech.close(id) }
}
#endif
