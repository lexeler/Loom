#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import PlatformServices
import PlatformWindows
import WinSDK

private extension HostObservers {
    func notifyLater() {
        DispatchQueue.global(qos: .utility).async { [self] in
            notify()
            loom_host_signal()
        }
    }
}

final class HostPower: WindowsPowerSource {
    private static let observers: HostObservers = HostObservers(start: { loom_power_observe { HostPower.observers.notifyLater() } }, stop: { loom_power_stop() })

    func currentPowerStatus() -> WindowsPowerStatus? {
        defer { loom_host_signal() }
        var status = SYSTEM_POWER_STATUS()
        guard GetSystemPowerStatus(&status) else { return nil }
        return WindowsPowerStatus(batteryFlag: status.BatteryFlag, batteryLifePercent: status.BatteryLifePercent)
    }

    func observePowerChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        defer { loom_host_signal() }
        return Self.observers.add(handler)
    }
}

final class HostMemory: WindowsMemorySource {
    private static let observers: HostObservers = HostObservers(start: { loom_memory_observe { HostMemory.observers.notifyLater() } }, stop: { loom_memory_stop() })

    func currentMemoryStatus() -> WindowsMemoryStatus? {
        var status = MEMORYSTATUSEX()
        status.dwLength = DWORD(MemoryLayout<MEMORYSTATUSEX>.size)
        guard GlobalMemoryStatusEx(&status) else { return nil }
        return WindowsMemoryStatus(isPhysicalMemoryLow: loom_memory_low(), availableCommit: status.ullAvailPageFile, commitLimit: status.ullTotalPageFile)
    }

    func observeLowMemory(_ handler: @escaping () -> Void) -> PlatformObservation { Self.observers.add(handler) }

    static func repeating(_ read: @escaping () -> Void) -> PlatformObservation {
        PlatformBlockObservation.repeating(every: 10) {
            read()
            loom_host_signal()
        }
    }
}
#endif
