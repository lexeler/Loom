#if os(Windows)
import CLoomHost
import Foundation
import LoomRenderer
import ucrt

enum SystemTimeZone {
    static func use() {
        guard ProcessInfo.processInfo.environment["TZ"] == nil else { return }
        loom_time_zone { name in
            guard _putenv_s("TZ", name) == 0 else { return }
            NSTimeZone.resetSystemTimeZone()
            _ = TimeZone.current
            _ = _putenv_s("TZ", "")
        }
    }
}
#endif
