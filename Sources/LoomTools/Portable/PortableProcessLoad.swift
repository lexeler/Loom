#if LOOM_PORTABLE
import Foundation
#if canImport(Darwin)
import LoomBenchSupport
#elseif os(Windows)
import WinSDK
#endif

enum LoomProcessLoad {
    static func commitFrame() {}

    #if os(Windows)
    static func footprintKB() -> Double {
        var counters = PROCESS_MEMORY_COUNTERS()
        guard K32GetProcessMemoryInfo(GetCurrentProcess(), &counters, DWORD(MemoryLayout<PROCESS_MEMORY_COUNTERS>.size)) else { return 0 }
        return Double(counters.PagefileUsage) / 1024
    }

    static func cpuMilliseconds() -> Double {
        var created = FILETIME(), exited = FILETIME(), kernel = FILETIME(), user = FILETIME()
        guard GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user) else { return 0 }
        return [kernel, user].reduce(0) { $0 + Double(UInt64($1.dwHighDateTime) << 32 | UInt64($1.dwLowDateTime)) / 10_000 }
    }
    #else
    static func footprintKB() -> Double {
        #if canImport(Darwin)
        return LoomBenchCounters.footprintKB()
        #else
        return (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)).map(privateKB) ?? 0
        #endif
    }

    static func cpuMilliseconds() -> Double {
        var time = timespec()
        guard clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time) == 0 else { return 0 }
        return Double(time.tv_sec) * 1000 + Double(time.tv_nsec) / 1e6
    }
    #endif

    static func privateKB(ofStatus text: String) -> Double {
        text.split(separator: "\n").reduce(0) { sum, line in
            let words = line.split { $0 == " " || $0 == "\t" }
            guard words.count > 1, words[0] == "RssAnon:" || words[0] == "VmSwap:" else { return sum }
            return sum + (Double(words[1]) ?? 0)
        }
    }
}
#endif
