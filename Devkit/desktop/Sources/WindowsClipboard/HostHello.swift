#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import PlatformServices
import PlatformWindows

final class HostHello: WindowsHelloHost {
    private static let stateReplies = HostReplies<WindowsHelloState>()
    private static let verifyReplies = HostReplies<Int32>()

    private let window: () -> UInt64

    init(window: @escaping () -> UInt64 = { 0 }) {
        self.window = window
    }

    func readState(reply: @escaping (WindowsHelloState) -> Void) {
        let id = Self.stateReplies.add(reply)
        let started = loom_hello_state(id) { id, availability, present, enrolled in
            let state = WindowsHelloState(
                availability: availability,
                present: WindowsBiometricFactors(rawValue: present),
                enrolled: WindowsBiometricFactors(rawValue: enrolled)
            )
            WindowsPlatform.onMain { HostHello.stateReplies.answer(id, state) }
        }
        if !started {
            let unavailable = WindowsHelloState(
                availability: WindowsHelloAvailability.deviceNotPresent.rawValue,
                present: [],
                enrolled: []
            )
            WindowsPlatform.onMain { HostHello.stateReplies.answer(id, unavailable) }
        }
    }

    func requestVerification(message: String, reply: @escaping (_ result: Int32) -> Void) -> PlatformObservation {
        let id = Self.verifyReplies.add(reply)
        let started = loom_hello_verify(id, window(), message) { id, result in
            WindowsPlatform.onMain { HostHello.verifyReplies.answer(id, result) }
        }
        if !started {
            WindowsPlatform.onMain { HostHello.verifyReplies.answer(id, WindowsHelloResult.deviceNotPresent.rawValue) }
            return PlatformBlockObservation {}
        }
        let lock = NSLock()
        var isCancelled = false
        return PlatformBlockObservation {
            let cancels: Bool = lock.withLock {
                defer { isCancelled = true }
                return !isCancelled
            }
            guard cancels else { return }
            HostHello.verifyReplies.remove(id)
            loom_hello_cancel(id)
        }
    }
}
#endif
