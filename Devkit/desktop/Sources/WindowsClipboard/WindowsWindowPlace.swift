#if LOOM_PLATFORM_SERVICES
import Foundation
import HostInput
import PlatformServices
import PlatformWindows

final class WindowsWindowPlace {
    private static let memory: TimeInterval = 1

    private let monitors: () -> [WindowsMonitor]
    private let lock = NSLock()
    private var cached: (layout: WindowsDisplayLayout, at: TimeInterval)?

    init(monitors: @escaping () -> [WindowsMonitor]) { self.monitors = monitors }

    func frame(of place: HostInputPlace) -> CGRect? {
        let scale = place.scale.isFinite && place.scale > 0 ? place.scale : 1
        let left = Int((place.origin.x * scale).rounded()), top = Int((place.origin.y * scale).rounded())
        let physical = WindowsRect(left: left, top: top, right: left + Int((place.size.width * scale).rounded()), bottom: top + Int((place.size.height * scale).rounded()))
        return layout().frame(of: physical)
    }

    private func layout() -> WindowsDisplayLayout {
        let now = ProcessInfo.processInfo.systemUptime
        if let known = lock.withLock({ cached.flatMap { now - $0.at < Self.memory ? $0.layout : nil } }) { return known }
        let found = WindowsDisplayLayout(monitors())
        lock.withLock { cached = (found, now) }
        return found
    }
}
#endif
