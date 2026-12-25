#if LOOM_CAPTURE && LOOM_PORTABLE
#if os(macOS)
import LoomBenchSupport

enum HostMemory {
    static let isReadable = true
    static var megabytes: Double { LoomBenchCounters.footprintKB() / 1024 }
}
#else
import LoomBenchScenes

typealias HostMemory = ProcessMemory
#endif
#endif
