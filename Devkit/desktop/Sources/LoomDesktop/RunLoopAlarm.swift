#if !os(Linux)
enum RunLoopAlarm {
    static let isDue = false
    static func follow() {}
    static func attend(_ work: () -> Void) { work() }
}
#else
import CLoomHost
import CoreFoundation
import Foundation

enum RunLoopAlarm {
    static var ring: () -> Void = { loom_host_signal() }
    private static let queue = DispatchQueue(label: "loom.host.timers")
    private static var source: DispatchSourceTimer?
    private static var due: Double?

    private static var next: Double? {
        let date = CFRunLoopGetNextTimerFireDate(CFRunLoopGetMain(), kCFRunLoopDefaultMode)
        return date > 0 && date.isFinite ? date : nil
    }

    static var isDue: Bool { next.map { $0 <= CFAbsoluteTimeGetCurrent() } ?? false }

    static func follow() {
        let next = GlassHost.capturing ? nil : next
        guard abs((next ?? .greatestFiniteMagnitude) - (due ?? .greatestFiniteMagnitude)) > 0.001 else { return }
        source?.cancel()
        (source, due) = (nil, next)
        guard let next else { return }
        let wait = min(max(0.001, next - CFAbsoluteTimeGetCurrent()), 3600), ring = ring
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + wait, leeway: .milliseconds(1))
        source.setEventHandler { ring() }
        source.resume()
        self.source = source
    }

    static func attend(_ work: () -> Void) {
        work()
        source?.cancel()
        (source, due) = (nil, nil)
        follow()
    }
}
#endif
