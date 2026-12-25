#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformServices
import PlatformWindows

final class WindowsScreens: PlatformScreens, PlatformWindowInspecting {
    typealias Listed = (monitor: WindowsMonitor, isActive: Bool)

    private static let listing = NSLock()
    private static var listed: [Listed] = []
    private static weak var followed: WindowsScreens?

    private let list: () -> [Listed]
    private let lock = NSLock()
    private var last: [PlatformScreen] = []
    private var lastID = 0
    private var handlers: [Int: () -> Void] = [:]

    init(list: @escaping () -> [Listed] = WindowsScreens.monitors) { self.list = list }

    var all: [PlatformScreen] { WindowsDisplayLayout(list().map(\.monitor)).screens }

    var main: PlatformScreen? {
        let monitors = list()
        let layout = WindowsDisplayLayout(monitors.map(\.monitor))
        return monitors.first(where: \.isActive).flatMap { layout.screen(for: $0.monitor.bounds) } ?? layout.screens.first
    }

    func inspectWindow(number: Int) -> PlatformWindowInfo? {
        PlatformScreensStore<WindowsDisplayLayout>(source: CurrentMonitors(list().map(\.monitor)), windows: HostProcessShell()).inspectWindow(number: number)
    }

    func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation {
        let screens = all
        let id = lock.withLock {
            if handlers.isEmpty { last = screens }
            lastID += 1
            handlers[lastID] = handler
            return lastID
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.handlers[id] = nil } }
    }

    func follow() {
        Self.followed = self
        _ = updateLayout()
        loom_displays_observe { WindowsScreens.followed?.changed() }
    }

    private func updateLayout() -> [PlatformScreen] {
        let monitors = list().map(\.monitor)
        let layout = WindowsDisplayLayout(monitors)
        loom_displays_reset()
        guard Set(layout.screens.map(\.backingScaleFactor)).count > 1, let top = layout.screens.first?.frame.maxY else { return layout.screens }
        func place(_ frame: CGRect) -> LoomWindowPlace {
            LoomWindowPlace(state: 0, x: Float(frame.minX), y: Float(top - frame.maxY), width: Float(frame.width), height: Float(frame.height))
        }
        for screen in layout.screens {
            guard let bounds = monitors.map(\.bounds).first(where: { layout.screen(for: $0) == screen }) else { continue }
            loom_displays_place(Int32(bounds.left), Int32(bounds.top), Float(screen.backingScaleFactor), place(screen.frame), place(screen.visibleFrame))
        }
        return layout.screens
    }

    func changed() {
        let screens = updateLayout()
        let ids = lock.withLock { () -> [Int] in
            guard screens != last else { return [] }
            last = screens
            return handlers.keys.sorted()
        }
        for id in ids { lock.withLock { handlers[id] }?() }
    }

    static func monitors() -> [Listed] {
        listing.withLock {
            listed = []
            loom_displays_list { path, display in
                let bounds = WindowsRect(left: Int(display.left), top: Int(display.top), right: Int(display.right), bottom: Int(display.bottom))
                let work = WindowsRect(left: Int(display.work_left), top: Int(display.work_top), right: Int(display.work_right), bottom: Int(display.work_bottom))
                WindowsScreens.listed.append((WindowsMonitor(devicePath: String(cString: path), bounds: bounds, workArea: work, dpi: Int(display.dpi),
                                                             refreshRate: Double(display.refresh), isPrimary: display.primary), display.active))
            }
            return listed
        }
    }
}

private final class CurrentMonitors: WindowsDisplaySource {
    private let monitors: [WindowsMonitor]

    init(_ monitors: [WindowsMonitor]) { self.monitors = monitors }

    func currentMonitors() -> [WindowsMonitor] { monitors }
    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}
#endif
