#if LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import PlatformServices
import PlatformWindows

private final class VisibilityObservers {
    private let lock = NSLock()
    private let start: () -> Void
    private let stop: () -> Void
    private var lastID = 0
    private var handlers: [Int: (Bool) -> Void] = [:]

    init(start: @escaping () -> Void = {}, stop: @escaping () -> Void = {}) {
        (self.start, self.stop) = (start, stop)
    }

    func add(_ handler: @escaping (Bool) -> Void) -> PlatformObservation {
        let id = lock.withLock { () -> Int in
            if handlers.isEmpty { start() }
            lastID += 1
            handlers[lastID] = handler
            return lastID
        }
        return PlatformBlockObservation { [self] in
            lock.withLock {
                handlers[id] = nil
                if handlers.isEmpty { stop() }
            }
        }
    }

    func notify(_ isVisible: Bool) {
        for handler in lock.withLock({ Array(handlers.values) }) { handler(isVisible) }
    }
}

final class HostFilePreviews: WindowsFilePreviewBus {
    #if os(Windows)
    private static let replies = HostReplies<Bool>()
    private static let nativeObservers = VisibilityObservers(
        start: { _ = loom_file_preview_observe { isVisible in HostFilePreviews.visibilityChanged(isVisible) } },
        stop: { loom_file_preview_stop() }
    )

    static func visibilityChanged(_ isVisible: Bool) {
        WindowsPlatform.onMain { nativeObservers.notify(isVisible) }
    }
    #endif

    private let showHandler: (UInt64, String, String, @escaping (Bool) -> Void) -> Void
    private let hideHandler: () -> Void
    private let observeHandler: (@escaping (Bool) -> Void) -> PlatformObservation
    private let window: () -> UInt64

    convenience init(window: @escaping () -> UInt64 = { 0 }) {
        #if os(Windows)
        self.init(
            show: { owner, path, title, reply in
                let id = Self.replies.add(reply)
                let started = loom_file_preview_show(id, owner, path, title) { id, shown in
                    WindowsPlatform.onMain { HostFilePreviews.replies.answer(id, shown) }
                }
                if !started {
                    WindowsPlatform.onMain { HostFilePreviews.replies.answer(id, false) }
                }
            },
            hide: { loom_file_preview_hide() },
            observe: { handler in Self.nativeObservers.add(handler) },
            window: window
        )
        #else
        self.init(
            show: { _, _, _, reply in reply(false) },
            hide: {},
            start: { _ in },
            stop: {},
            window: window
        )
        #endif
    }

    init(
        show: @escaping (UInt64, String, String, @escaping (Bool) -> Void) -> Void,
        hide: @escaping () -> Void,
        start: @escaping (@escaping (Bool) -> Void) -> Void,
        stop: @escaping () -> Void,
        window: @escaping () -> UInt64 = { 0 }
    ) {
        var notify: ((Bool) -> Void)?
        let observers = VisibilityObservers(start: { start { notify?($0) } }, stop: stop)
        notify = { [weak observers] isVisible in observers?.notify(isVisible) }
        showHandler = show
        hideHandler = hide
        observeHandler = { observers.add($0) }
        self.window = window
    }

    private init(
        show: @escaping (UInt64, String, String, @escaping (Bool) -> Void) -> Void,
        hide: @escaping () -> Void,
        observe: @escaping (@escaping (Bool) -> Void) -> PlatformObservation,
        window: @escaping () -> UInt64
    ) {
        showHandler = show
        hideHandler = hide
        observeHandler = observe
        self.window = window
    }

    func showPreview(path: String, title: String, reply: @escaping (Bool) -> Void) {
        showHandler(window(), path, title, reply)
    }

    func hidePreview() {
        hideHandler()
    }

    func observePreviewer(_ isVisible: @escaping (Bool) -> Void) -> PlatformObservation {
        observeHandler(isVisible)
    }
}
#endif
