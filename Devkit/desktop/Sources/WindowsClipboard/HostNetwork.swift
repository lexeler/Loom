#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import PlatformServices
import PlatformWindows

final class HostNetwork: WindowsNetworkSource {
    private static let observers = HostObservers()

    func currentNetworkState() -> WindowsNetworkState? {
        defer { loom_host_signal() }
        let network = loom_network_state()
        guard network.known else { return nil }
        return WindowsNetworkState(connectivity: WindowsConnectivity(rawValue: network.connectivity), cost: WindowsConnectionCost(rawValue: network.cost))
    }

    func observeNetworkChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        let observation = Self.observers.add(handler)
        loom_network_observe { HostNetwork.changed() }
        loom_host_signal()
        return observation
    }

    static func changed() {
        observers.notify()
        loom_host_signal()
    }
}
#endif
