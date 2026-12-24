#if LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformServices
import PlatformWindows

final class HostAssistive: WindowsAssistiveSource {
    #if os(Windows)
    private static let nativeObservers = HostObservers(
        start: { _ = loom_assistive_observe { HostAssistive.changed() } },
        stop: { loom_assistive_stop() }
    )

    static func changed() {
        DispatchQueue.global(qos: .utility).async {
            nativeObservers.notify()
            loom_host_signal()
        }
    }
    #endif

    private let readScreenReader: () -> Bool
    private let observe: (@escaping () -> Void) -> PlatformObservation
    private let speak: (UInt64, String) -> Void
    private let window: () -> UInt64

    convenience init(window: @escaping () -> UInt64 = { 0 }) {
        #if os(Windows)
        self.init(
            screenReader: { loom_assistive_screen_reader() },
            observe: { handler in Self.nativeObservers.add(handler) },
            announce: { handle, text in _ = loom_assistive_announce(handle, text) },
            window: window
        )
        #else
        self.init(
            screenReader: { false },
            start: { _ in },
            stop: {},
            announce: { _, _ in },
            window: window
        )
        #endif
    }

    init(
        screenReader: @escaping () -> Bool,
        start: @escaping (@escaping () -> Void) -> Void,
        stop: @escaping () -> Void,
        announce: @escaping (UInt64, String) -> Void,
        window: @escaping () -> UInt64 = { 0 }
    ) {
        var notify: (() -> Void)?
        let observers = HostObservers(start: { start { notify?() } }, stop: stop)
        notify = { [weak observers] in observers?.notify() }
        readScreenReader = screenReader
        observe = { observers.add($0) }
        speak = announce
        self.window = window
    }

    private init(
        screenReader: @escaping () -> Bool,
        observe: @escaping (@escaping () -> Void) -> PlatformObservation,
        announce: @escaping (UInt64, String) -> Void,
        window: @escaping () -> UInt64
    ) {
        readScreenReader = screenReader
        self.observe = observe
        speak = announce
        self.window = window
    }

    func currentAssistiveState() -> WindowsAssistiveState {
        WindowsAssistiveState(screenReaderEnabled: readScreenReader())
    }

    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        observe(handler)
    }

    func announce(_ text: String) {
        speak(window(), text)
    }
}
#endif
