import HostInput
import PlatformLinux
import PlatformServices

protocol PortalContrastBus: AnyObject {
    var highContrast: Bool { get }
    func observeContrast(_ handler: @escaping () -> Void) -> PlatformObservation
}

final class PortalAccessibilitySource: LinuxAccessibilitySource {
    private let appearance: PortalAppearance?
    private let contrast: PortalContrastBus?
    private let assistive: HostAssistive?

    init(appearance: PortalAppearance?, contrast: PortalContrastBus?, assistive: HostAssistive?) {
        self.appearance = appearance
        self.contrast = contrast
        self.assistive = assistive
    }

    func currentState() -> LinuxAccessibilityState {
        LinuxAccessibilityState(reduceMotion: appearance?.reduceMotion ?? false, reduceTransparency: contrast?.highContrast ?? false,
                                screenReaderEnabled: assistive?.screenReaderEnabled ?? false)
    }

    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        let observations = [appearance?.observeDisplayOptions(handler), contrast?.observeContrast(handler), assistive?.observeChanges(handler)]
        return PlatformBlockObservation { observations.forEach { $0?.cancel() } }
    }

    func announce(_ text: String) { assistive?.announce(text) }
}
