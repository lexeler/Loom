import CLoomHost
import Foundation
import HostInput
import PlatformLinux
import PlatformServices

public final class HostSessionBus: DesktopSessionBus {
    public static let shared = HostSessionBus()
    private let lock = NSLock()
    private var lastID: UInt64 = 0
    private let watchers = HostEventObservers<(id: UInt64, signal: DesktopSessionSignal, handled: () -> Void)>()

    private init() {}

    public func observe(_ handler: @escaping (DesktopSessionSignal, @escaping () -> Void) -> Void) -> PlatformObservation {
        let id = lock.withLock {
            lastID &+= 1
            return lastID
        }
        let listening = watchers.add { watcher in
            if watcher.id == id { handler(watcher.signal, watcher.handled) }
        }
        loom_session_observe(id) { signal, id, on, delay in HostSessionBus.shared.receive(signal, id: id, on: on == 1, delay: UInt64(delay)) }
        return PlatformBlockObservation {
            listening.cancel()
            loom_session_stop(id)
        }
    }

    private func receive(_ signal: UInt32, id: UInt64, on: Bool, delay: UInt64) {
        let signals: [DesktopSessionSignal] = [.sleeping(on), .screenSaver(on), .active(on), .locked(on), .displaysAsleep(on), .loginServiceLost, .screenSaverServiceLost, .displayServiceLost]
        guard signals.indices.contains(Int(signal)) else { return }
        watchers.notify((id, signals[Int(signal)], { loom_session_allow_sleep(delay) }))
    }
}
