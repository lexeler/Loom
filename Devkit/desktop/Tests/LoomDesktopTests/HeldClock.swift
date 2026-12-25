@testable import LoomDesktop
import LoomCore
@testable import LoomNavigation

#if LOOM_PORTABLE
enum HeldClock {
    static var start: Double { max(LoomHostClock.now, LoomHostMotion.latest) + 1 }

    static func letGo() { (Desktop.ahead, LoomHostMotion.now) = (0, { LoomHostClock.now }) }

    static func catchUp() { Desktop.ahead = max(Desktop.ahead, LoomHostMotion.latest - LoomHostClock.now) }
}
#endif
