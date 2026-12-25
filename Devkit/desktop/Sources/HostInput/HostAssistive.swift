#if LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformServices

public final class HostAssistive {
    private let readScreenReader: () -> Bool
    private let observers: HostObservers
    private let speak: (UInt64, String) -> Void
    private let window: () -> UInt64

    public convenience init(
        screenReader: @escaping () -> Bool,
        start: @escaping (@escaping () -> Void) -> Void,
        stop: @escaping () -> Void,
        announce: @escaping (UInt64, String) -> Void,
        window: @escaping () -> UInt64 = { 0 }
    ) {
        var notify: (() -> Void)?
        let observers = HostObservers(start: { start { notify?() } }, stop: stop)
        notify = { [weak observers] in observers?.notify() }
        self.init(screenReader: screenReader, observers: observers, announce: announce, window: window)
    }

    private init(
        screenReader: @escaping () -> Bool,
        observers: HostObservers,
        announce: @escaping (UInt64, String) -> Void,
        window: @escaping () -> UInt64
    ) {
        readScreenReader = screenReader
        self.observers = observers
        speak = announce
        self.window = window
    }

    public var screenReaderEnabled: Bool { readScreenReader() }

    public func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation { observers.add(handler) }

    public func announce(_ text: String) { speak(window(), text) }
}

#if os(Linux) || os(Windows)
extension HostAssistive {
    private static let nativeObservers = HostObservers(
        start: { _ = loom_assistive_observe { HostAssistive.changed() } },
        stop: { loom_assistive_stop() }
    )

    public convenience init(announce: @escaping (UInt64, String) -> Void, window: @escaping () -> UInt64 = { 0 }) {
        self.init(screenReader: { loom_assistive_screen_reader() }, observers: Self.nativeObservers, announce: announce, window: window)
    }

    public static func changed() {
        DispatchQueue.global(qos: .utility).async {
            nativeObservers.notify()
            loom_host_signal()
        }
    }
}
#endif
#endif
