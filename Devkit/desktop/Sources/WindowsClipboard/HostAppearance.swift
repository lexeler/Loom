#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import HostInput
import PlatformServices
import PlatformWindows

final class HostAppearance: WindowsSettingsSource {
    private static let observers = HostObservers()

    func currentSettings() -> WindowsSystemSettingsSnapshot {
        let state = loom_appearance_state()
        guard state.known else { return WindowsSystemSettingsSnapshot() }
        return WindowsSystemSettingsSnapshot(appsUseLightTheme: state.dark ? 0 : 1, accentColorABGR: state.accent,
                                             clientAreaAnimation: state.animations, enableTransparency: state.transparency ? 1 : 0)
    }

    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        let observation = Self.observers.add(handler)
        loom_appearance_observe { HostAppearance.changed() }
        return observation
    }

    static func changed() { observers.notify() }
}
#endif
