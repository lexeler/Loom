import Foundation
import LoomCore
import LoomCoreAnimation

enum LoomFrameCommit {
    static var transaction = LoomAnimationTransaction()
    private static var scheduler = LoomFrameCommitScheduler()
    private static var retired = LoomRetirement<AnyObject>()
    static var shaderContentsChanged: (() -> Void)?

    static var defers: Bool { scheduler.defers }
    static var hasPending: Bool { scheduler.hasPending }
    static var queuesHostWork: Bool { scheduler.queuesHostWork(isMainThread: Thread.isMainThread) }

    static func waitsForFrame() -> Bool { defers || (!scheduler.inFrame && Thread.isMainThread && LoomFrameClock.requestFrame()) }

    static func drainInFrame() {
        guard hasPending || scheduler.pendingTimedCount > 0 else { return }
        frame(bracket: true) {}
    }

    static func beginFrames() {
        scheduler.beginFrames()
    }

    static func endFrames() {
        let result = scheduler.endFrames()
        if result.releaseRetired {
            LoomRetiredContents.releaseLater()
            let held = retired.takeAll()
            if !held.isEmpty { DispatchQueue.main.async { withExtendedLifetime(held) {} } }
            let now = LoomHostClock.now
            if hasPending || result.timedWork.contains(where: { $0.due <= now }), LoomFrameClock.requestFrame() {
                scheduler.restore(result.timedWork)
            } else {
                scheduleTimedWork(result.timedWork)
            }
        }
        guard result.shouldScheduleDrain else { return }
        DispatchQueue.main.async {
            guard scheduler.finishScheduledDrain() else { return }
            drainOwnTransaction()
        }
    }

    static func deliver(refreshingShaders: Bool = false, _ action: @escaping () -> Void) {
        if scheduler.enqueueDelivery(refreshingShaders: refreshingShaders, action) { return }
        if waitsForFrame(), scheduler.enqueueDelivery(refreshingShaders: refreshingShaders, action) { return }
        LoomLayerTransaction.begin(animated: false)
        action()
        LoomLayerTransaction.commit()
        if refreshingShaders { contentsChanged() }
    }

    static func perform(_ action: @escaping () -> Void) {
        if scheduler.enqueueHostWork(isMainThread: Thread.isMainThread, action) { return }
        action()
    }

    static func retire(_ layer: AnyObject) {
        guard defers else { return }
        retired.retire(layer)
    }

    static func releaseRetired() {
        let now = LoomHostClock.now
        let outlived = transaction.targetTime.map { retired.turn(to: $0, now: now) } ?? retired.turnIfStalled(now: now)
        withExtendedLifetime(outlived) {}
    }

    static func deferWork(requestsFrame: Bool = true, _ work: @escaping () -> Void) -> Bool {
        (requestsFrame ? waitsForFrame() : defers) && scheduler.deferWork(work)
    }

    static func afterAnimations(on layer: LoomAnimatedLayer, keys: [String], again: Bool = false, _ work: @escaping () -> Void) {
        let tracks = layer.timingTracks(for: keys), now = LoomHostClock.now
        let end = LoomAnimationTimingTrack.end(of: tracks, now: now) ?? now + (tracks.map(\.duration).max() ?? 0)
        after(end - now, if: { [weak layer] in layer != nil }) { [weak layer] in
            if let layer, timeLeft(on: layer, keys: keys, again: again) != nil { return afterAnimations(on: layer, keys: keys, again: true, work) }
            work()
            shaderContentsChanged?()
        }
    }

    static func timeLeft(on layer: LoomAnimatedLayer, keys: [String], again: Bool = false) -> Double? {
        let tracks = layer.timingTracks(for: keys).filter { !again || $0.startTime != nil }, now = LoomHostClock.now
        guard let end = LoomAnimationTimingTrack.end(of: tracks, now: now), end > now else { return nil }
        return end - now
    }

    static func after(_ delay: Double, if needed: @escaping () -> Bool = { true }, _ work: @escaping () -> Void) {
        if scheduler.scheduleInNextFrame(now: LoomHostClock.now + delay, if: needed, work) { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + delay, leeway: .milliseconds(1))
        timer.setEventHandler {
            timer.cancel()
            if needed(), !inNextFrame(work) { work() }
        }
        timer.resume()
    }

    static func inNextFrame(_ work: @escaping () -> Void) -> Bool {
        guard waitsForFrame() else { return false }
        return scheduler.scheduleInNextFrame(now: LoomHostClock.now, work)
    }

    static func runDueWork() {
        for work in scheduler.takeDueWork(now: LoomHostClock.now) { work() }
    }

    private static func scheduleTimedWork(_ pending: [LoomFrameCommitScheduler.TimedWork]) {
        for item in pending {
            after(max(0, item.due - LoomHostClock.now), if: item.needed, item.work)
        }
    }

    static func frame(bracket: Bool = false, drains: Bool = true, _ step: () -> Void) {
        let decision = scheduler.enterFrame(bracket: bracket, drains: drains)
        defer { scheduler.exitFrame() }
        switch decision {
        case .nested:
            step()
        case let .topLevel(shouldBracket):
            LoomRetiredContents.release()
            LoomLayerTransaction.joinRunLoopCommit()
            releaseRetired()
            guard shouldBracket else {
                step()
                return
            }
            LoomLayerTransaction.begin()
            drain()
            step()
            LoomLayerTransaction.commit()
        }
    }

    static func tick(active: Bool, _ step: () -> Void) {
        defer { scheduler.finishTick() }
        if scheduler.shouldBracketTick(active: active) {
            frame(bracket: true, step)
        } else {
            step()
        }
    }

    private static func drainOwnTransaction() {
        guard hasPending else { return }
        LoomLayerTransaction.begin()
        drain()
        LoomLayerTransaction.commit()
    }

    private static func drain() {
        runDueWork()
        for work in scheduler.takeFrameWork() { work() }
        for work in scheduler.takeHostWork() { work() }
        let batch = scheduler.takeDeliveries()
        guard !batch.deliveries.isEmpty else { return }
        LoomLayerTransaction.begin(animated: false)
        for action in batch.deliveries { action() }
        LoomLayerTransaction.commit()
        if batch.refreshesShaders { contentsChanged() }
    }

    private static func contentsChanged() {
        shaderContentsChanged?()
        LoomPanelContents.contentsChanged()
    }
}

enum LoomRetiredContents {
    private static var retired: [Any] = []
    private static var hopScheduled = false
    private static let queue = DispatchQueue(label: "loom.retired-contents", qos: .userInteractive)

    static func retire(_ contents: Any?) {
        guard LoomFrameCommit.defers, let old = contents else { return }
        retired.append(old)
    }

    static func releaseLater() {
        guard !retired.isEmpty, !hopScheduled else { return }
        hopScheduled = true
        DispatchQueue.main.async {
            hopScheduled = false
            release()
        }
    }

    static func release() {
        guard !retired.isEmpty else { return }
        var taken: [Any] = []
        swap(&taken, &retired)
        let released = taken
        queue.async { withExtendedLifetime(released) {} }
    }
}
