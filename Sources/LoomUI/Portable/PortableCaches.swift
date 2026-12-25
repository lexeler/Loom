#if LOOM_PORTABLE
import Foundation

public enum LoomCaches {
    public static func purge() { LoomUserPrelude.purgeRetained() }
    public static func relieveAllocatorSoon(after delay: Double = 2) {}
}
#endif
