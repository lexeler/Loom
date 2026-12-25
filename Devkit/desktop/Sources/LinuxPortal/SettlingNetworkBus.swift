import Foundation
import PlatformLinux
import PlatformServices

final class SettlingNetworkBus: PortalNetworkBus {
    private final class Reminder: PlatformObservation {
        private let lock = NSLock()
        private let queue = DispatchQueue(label: "loom.network", qos: .utility)
        private let pauses: [DispatchTimeInterval]
        private var handler: (() -> Void)?
        private var source: PlatformObservation?
        private var change = 0

        init(_ pauses: [DispatchTimeInterval], _ handler: @escaping () -> Void) { (self.pauses, self.handler) = (pauses, handler) }

        deinit { source?.cancel() }

        func follow(_ source: PlatformObservation) { lock.withLock { self.source = source } }

        func changed() {
            let change = lock.withLock {
                self.change += 1
                return self.change
            }
            remind(change, pauses[...])
        }

        func cancel() {
            let source = lock.withLock {
                defer { (self.source, handler) = (nil, nil) }
                return self.source
            }
            source?.cancel()
        }

        private func remind(_ change: Int, _ pauses: ArraySlice<DispatchTimeInterval>) {
            guard let handler = lock.withLock({ change == self.change ? self.handler : nil }) else { return }
            handler()
            guard let pause = pauses.first else { return }
            queue.asyncAfter(deadline: .now() + pause) { [weak self] in self?.remind(change, pauses.dropFirst()) }
        }
    }

    private let bus: PortalNetworkBus
    private let pauses: [DispatchTimeInterval]

    init(_ bus: PortalNetworkBus, pauses: [DispatchTimeInterval] = [100, 200, 400, 800, 1600, 3200].map { .milliseconds($0) }) { (self.bus, self.pauses) = (bus, pauses) }

    func readNetworkStatus(_ reply: @escaping (PortalNetworkStatus?) -> Void) { bus.readNetworkStatus(reply) }

    func onNetworkChange(_ handler: @escaping () -> Void) -> PlatformObservation {
        let reminder = Reminder(pauses, handler)
        reminder.follow(bus.onNetworkChange { [weak reminder] in reminder?.changed() })
        return reminder
    }
}
