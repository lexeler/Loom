#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import PlatformServices
import PlatformWindows

final class HostShortcuts: WindowsHookHost {
    private static let receivers = HostReplies<WindowsHookEvent>()

    func installHooks(_ receive: @escaping (WindowsHookEvent) -> Void) -> PlatformObservation? {
        let id = Self.receivers.add(receive)
        let input = PlatformBlockObservation {
            Self.receivers.remove(id)
            loom_shortcuts_stop(id)
        }
        let started = loom_shortcuts_start(id, { HostShortcuts.receivers.send($0, .keyboard(virtualKey: $1, scanCode: $2, flags: $3)) },
                                           { HostShortcuts.receivers.send($0, .mouse(message: $1, data: $2)) })
        return started ? input : nil
    }

    func scanCode(forVirtualKey virtualKey: UInt32) -> UInt32 { loom_shortcuts_scan_code(virtualKey) }
    func isKeyDown(_ virtualKey: UInt32) -> Bool { loom_shortcuts_key_down(virtualKey) }
}
#endif
