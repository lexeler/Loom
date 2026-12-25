#if LOOM_PORTABLE
import CLoomHost
import Foundation
import LoomCore
import LoomUI
#if LOOM_PLATFORM_SERVICES
import HostInput
import PlatformServices
#if os(Linux)
import LinuxPortal
#elseif os(Windows)
import WindowsClipboard
#endif
#endif

extension Desktop {
    #if LOOM_PLATFORM_SERVICES
    static var displays: PlatformObservation?
    static var network: PlatformObservation?
    static var settings: [PlatformObservation] = []
    private static var appearance: PlatformObservation?

    static func followSystem() {
        let application = Platform.current.application
        SystemTheme.isDark = application.effectiveAppearance == .dark
        appearance = application.observeAppearance {
            SystemTheme.isDark = application.effectiveAppearance == .dark
            for window in windows.values {
                window.perform { window.shown.forEach { $0.followSystemTheme() } }
            }
        }
        LoomStandardLibrary.reduceMotionSource = (
            current: { Platform.current.accessibility.reduceMotion },
            observe: { Platform.current.accessibility.observeDisplayOptions($0).cancel })
        SystemDisplay.follow(reduceTransparency: { Platform.current.accessibility.reduceTransparency },
                             observe: { Platform.current.accessibility.observeDisplayOptions($0).cancel })
    }

    static func installPlatform(followsSystem: Bool) {
        #if os(Linux)
        HostWebViews.makePane = { WebPane() }
        CameraRecording.makeLayer = { CameraLayer() }
        LinuxPlatform.speak = { Desktop.announce($0) }
        LinuxPlatform.install()
        running = LinuxPlatform.run
        #elseif os(Windows)
        HostWebViews.makePane = { WebPane() }
        CameraRecording.makeLayer = { CameraLayer() }
        WindowsPlatform.install()
        running = WindowsPlatform.run
        loom_host_attend { RunLoopAlarm.attend(WindowsPlatform.drain) }
        #endif
        if followsSystem { followSystem() }
        Screen.beep = { Platform.current.sounds.beep() }
        #if os(Linux)
        let copy = LinuxPlatform.copyThroughPasteboard()
        #elseif os(Windows)
        let copy: ((String) -> Bool)? = WindowsPlatform.copy
        #else
        let copy: ((String) -> Bool)? = nil
        #endif
        if let copy {
            Screen.copy = copy
            LoomTypesetEditor.pastesText = { Platform.current.pasteboard.string(forType: .string) }
            loom_host_on_paste {
                if Desktop.stage?.takesPaste() == true { return }
                guard let screen = Desktop.screen, screen.editing,
                      let text = Platform.current.pasteboard.string(forType: .string) else { return }
                screen.paste(text)
            }
        }
    }
    #else
    static func installPlatform(followsSystem _: Bool) {}
    #endif

    static func installSpeller(inBackground: Bool) {
        Screen.speller = Speller.make(inBackground: inBackground)
        Screen.speller?.onChange = { for window in windows.values { window.perform { loom_host_redraw() } } }
    }
}
#endif
