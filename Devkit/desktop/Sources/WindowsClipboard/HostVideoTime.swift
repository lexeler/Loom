#if os(Windows) && LOOM_PLATFORM_SERVICES
import PlatformServices

enum HostVideoTime {
    static let second: Int64 = 10_000_000

    static func seconds(_ ticks: Int64) -> Double { Double(ticks) / Double(second) }

    static func ticks(_ time: PlatformVideoTime) -> Int64? {
        let scale = Int64(time.timescale)
        let whole = (time.ticks / scale).multipliedReportingOverflow(by: second)
        let sum = whole.partialValue.addingReportingOverflow(time.ticks % scale * second / scale)
        return whole.overflow || sum.overflow ? nil : sum.partialValue
    }
}
#endif
