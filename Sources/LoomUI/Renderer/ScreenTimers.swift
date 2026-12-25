import CLoomHost
import Foundation
import LoomCore

final class KeptTimer {
    private static let queue = DispatchQueue(label: "loom.kept.timers")

    private let interval: Double?
    private let fire: () -> Void
    private var due: DispatchTime
    private var source: DispatchSourceTimer?

    init(_ kind: LoomTimerKind, _ seconds: Double, _ fire: @escaping () -> Void) {
        self.fire = fire
        interval = kind == .every ? max(0.01, seconds) : nil
        due = .now() + seconds
        arm()
    }

    func cancel() {
        source?.cancel()
        source = nil
    }

    private func arm() {
        let source = DispatchSource.makeTimerSource(queue: Self.queue)
        source.schedule(deadline: due, leeway: .milliseconds(1))
        source.setEventHandler { [weak self] in
            DispatchQueue.main.async { self?.ring() }
            loom_host_signal()
        }
        source.resume()
        self.source = source
    }

    static func nextDue(after due: DispatchTime, interval: Double, now: DispatchTime) -> DispatchTime {
        let elapsed = now.uptimeNanoseconds, target = due.uptimeNanoseconds
        let late = elapsed > target ? Double(elapsed - target) / 1e9 : 0
        return due + interval * ((late / interval).rounded(.down) + 1)
    }

    private func ring() {
        guard source != nil else { return }
        cancel()
        if let interval {
            due = Self.nextDue(after: due, interval: interval, now: .now())
            arm()
        }
        fire()
    }
}

extension Screen {
    #if !LOOM_PORTABLE
    var shownSize: CGSize { size }
    #endif

    func sendMediaEvents() {
        for (e, event) in painter.mediaPlayers.takeEvents() { if let action = e.style.onChange { runtime.perform(action: action, on: e, arguments: [event]) } }
    }

    var keepsTimers: Bool { (openedSession?.runtime.trust ?? trust) == .app && document.meta["keepsTimers"]?.isTruthy == true }

    var isAttached: Bool {
        if RenderWindows.all.contains(where: { $0.screen === self }) { return true }
        guard let hosting, let root = hosting.parent.runtime.root else { return false }
        return (hosting.element === root || hosting.element.isDescendant(of: root)) && hosting.parent.isAttached
    }

    func timer(_ kind: LoomTimerKind, _ seconds: Double, _ fire: @escaping () -> Void) -> () -> Void {
        guard keepsTimers, !playsFixture, !GlassHost.capturing else { return clock.timer(kind, seconds, fire) }
        let timer = KeptTimer(kind, seconds) { [weak self] in
            guard let self else { return }
            var root = self
            while let parent = root.parent { root = parent }
            RenderWindows.holding(root).perform(fire)
        }
        return { timer.cancel() }
    }
}

public enum LeftTimers {
    private struct Timed {
        weak var screen: Screen?
        var wasAttached: Bool
    }

    private static var timed: [Timed] = []

    static func follow(_ screen: Screen) {
        timed.removeAll { $0.screen == nil || $0.screen === screen }
        if !screen.keepsTimers { timed.append(Timed(screen: screen, wasAttached: screen.isAttached)) }
    }

    public static func stop() {
        guard !timed.isEmpty else { return }
        timed = timed.compactMap { entry in
            guard let screen = entry.screen else { return nil }
            if screen.isAttached { return Timed(screen: screen, wasAttached: true) }
            guard entry.wasAttached else { return entry }
            screen.runtime.cancelScheduledActions()
            return nil
        }
    }
}
