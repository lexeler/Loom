#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

final class LoomHostedPace {
    static let hold = 0.15
    static let lead = 0.2
    static let dwell = 0.08
    static let startsPerPass = 4

    var follower: Int?
    var retries = false
    private(set) var velocity = CGPoint.zero
    private var offset: CGPoint?
    private var time = -Double.infinity

    func note(_ next: CGPoint, at now: Double) {
        guard next != offset else { return }
        if let offset, now - time < Self.hold {
            let interval = max(CGFloat(now - time), 0.004)
            velocity = CGPoint(x: (velocity.x + (next.x - offset.x) / interval) / 2, y: (velocity.y + (next.y - offset.y) / interval) / 2)
        } else {
            velocity = .zero
        }
        (offset, time) = (next, now)
    }

    func starts(in visible: CGRect, at now: Double) -> LoomHostedStarts {
        guard follower != nil, now - time < Self.hold else { return LoomHostedStarts(dwell: 0, budget: .max) { now } }
        let outruns = hypot(velocity.x, velocity.y) * CGFloat(Self.dwell + Self.lead) > max(visible.width, visible.height)
        return LoomHostedStarts(dwell: Self.dwell, budget: outruns ? 0 : Self.startsPerPass) { now }
    }
}

public extension LoomView {
    var pacesHostedStartsWhileScrolling: Bool {
        get { hostedPace.follower != nil }
        set {
            guard newValue != pacesHostedStartsWhileScrolling else { return }
            hostedPace.follower.map(removeScrollObserver)
            hostedPace.follower = newValue ? addScrollObserver { [weak self] in self?.hostedPace.note($0.scrollOffset, at: LoomHostMotion.now()) } : nil
            syncHostedPlayback()
        }
    }

    internal func admits(_ mounted: LoomMountedLayer, _ starts: inout LoomHostedStarts, in visible: CGRect) -> Bool {
        if mounted.isPlayable { return true }
        return admits(mounted.view.frame, since: &mounted.visibleSince, &starts, in: visible)
    }

    internal func admits(_ frame: CGRect, since: inout Double, _ starts: inout LoomHostedStarts, in visible: CGRect) -> Bool {
        if starts.dwell == 0 { return true }
        return starts.admits(since: &since, leaves: LoomHostedStarts.leaves(frame, visible: visible, velocity: hostedPace.velocity))
    }

    internal func retryHostedStarts() {
        guard !hostedPace.retries else { return }
        hostedPace.retries = true
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomHostedPace.dwell + 0.02) { [weak self] in
            guard let self else { return }
            self.hostedPace.retries = false
            self.syncHostedPlayback()
        }
    }
}
#endif
