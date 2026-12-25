#if os(macOS)
enum RunLoopAlarm {
    static func follow() {}
    static func attend(_ work: () -> Void) { work() }
}
#else
import CLoomHost
#if os(Linux)
import CoreFoundation
#endif
import Foundation

enum RunLoopAlarm {
    static var ring: () -> Void = { loom_host_signal() }
    private static let queue = DispatchQueue(label: "loom.host.timers")
    private static var source: DispatchSourceTimer?
    private static var due: Double?

    static func follow() {
        #if os(Linux)
        schedule(next)
        #else
        if !GlassHost.capturing { ring() }
        #endif
    }

    static func attend(_ work: () -> Void) {
        work()
        source?.cancel()
        (source, due) = (nil, nil)
        schedule(next)
    }

    #if os(Linux)
    private static var next: Double? {
        let date = CFRunLoopGetNextTimerFireDate(CFRunLoopGetMain(), kCFRunLoopDefaultMode)
        return date > 0 && date.isFinite ? date : nil
    }

    static var isDue: Bool { next.map { $0 <= Date.timeIntervalSinceReferenceDate } ?? false }
    #else
    private static var next: Double? {
        RunLoop.main.limitDate(forMode: .default).flatMap { $0 < .distantFuture ? $0.timeIntervalSinceReferenceDate : nil }
    }
    #endif

    private static func schedule(_ date: Double?) {
        let next = GlassHost.capturing ? nil : date
        guard abs((next ?? .greatestFiniteMagnitude) - (due ?? .greatestFiniteMagnitude)) > 0.001 else { return }
        source?.cancel()
        (source, due) = (nil, next)
        guard let next else { return }
        let wait = min(max(0.001, next - Date.timeIntervalSinceReferenceDate), 3600), ring = ring
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + wait, leeway: .milliseconds(1))
        source.setEventHandler { ring() }
        source.resume()
        self.source = source
    }
}
#endif
