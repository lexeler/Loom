import CLoomHost
import LoomCore
import LoomRenderer
#if os(macOS)
import AppKit

enum ReducedMotion {
    private static var voiceOver: NSKeyValueObservation?

    static func install() {
        LoomStandardLibrary.reduceMotionSource = (current: { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }, observe: observe)
    }

    static func followVoiceOver() {
        voiceOver = NSWorkspace.shared.observe(\.isVoiceOverEnabled, options: .initial) { workspace, _ in loom_screen_reader_changed(workspace.isVoiceOverEnabled) }
    }

    static func followTransparency() {
        SystemDisplay.follow(reduceTransparency: { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }, observe: observe)
    }

    private static func observe(_ changed: @escaping () -> Void) -> () -> Void {
        let center = NSWorkspace.shared.notificationCenter
        let token = center.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { _ in changed() }
        return { center.removeObserver(token) }
    }
}
#endif
