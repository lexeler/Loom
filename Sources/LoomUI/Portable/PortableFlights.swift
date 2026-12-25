#if LOOM_PORTABLE
import Foundation
import LoomCore

public protocol LoomFlightHost: AnyObject {
    func launch(_ launch: LoomFlightLaunch) -> Bool
    func cancel(_ id: String, animated: Bool)
    func isPending(_ id: String) -> Bool
    func isLanding(_ id: String) -> Bool
}

public enum LoomFlights {
    public static var host: (LoomHostWindow) -> LoomFlightHost? = { _ in nil }

    public static func isPending(_ id: String, in window: LoomHostWindow?) -> Bool { window.flatMap(host)?.isPending(id) == true }
    public static func isLanding(_ id: String, in window: LoomHostWindow?) -> Bool { window.flatMap(host)?.isLanding(id) == true }
    public static func isActive(_ id: String, in window: LoomHostWindow?) -> Bool { isPending(id, in: window) || isLanding(id, in: window) }
    public static func cancel(_ id: String, in window: LoomHostWindow?, animated: Bool) { window.flatMap(host)?.cancel(id, animated: animated) }

    @discardableResult
    public static func launch(_ launch: LoomFlightLaunch, in window: LoomHostWindow) -> Bool {
        cancel(launch.id, in: window, animated: false)
        return launch.isVisible && host(window)?.launch(launch) == true
    }
}
#endif
