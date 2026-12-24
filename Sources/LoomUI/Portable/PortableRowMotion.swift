#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation

public final class LoomRowMotion {
    public typealias Policy = LoomRowMotionPolicy

    public let policy: Policy
    private var depth = 0
    private var captured: [AnyHashable: (frame: CGRect, isClipped: Bool)] = [:]
    private var ghosts: [AnyHashable: AnyObject] = [:]
    private var pending = LoomRowMotionPlan()

    public init(policy: Policy) { self.policy = policy }

    public var isActive: Bool { depth > 0 }

    public func begin(view: LoomView?, removing: Set<AnyHashable> = [], reshaping: Set<AnyHashable> = [], rows: () -> [AnyHashable: Element]) {
        depth += 1
        guard depth == 1 else { return }
        forget()
        guard let view, view.window != nil else { return }
        let rows = rows()
        captured = rows.mapValues(view.surface.shownFrame)
        for id in removing { ghosts[id] = rows[id].flatMap(view.surface.ghost) }
    }

    public func end(_ motion: LoomRowMotionPlan, view: LoomView?, rows: () -> [AnyHashable: Element]) {
        pending.merge(motion)
        depth -= 1
        guard depth == 0 else { return }
        defer { forget() }
        guard let view, view.window != nil else { return }
        let motion = pending, rows = rows(), surface = view.surface
        surface.removeGhosts(Set(rows.keys))
        guard !motion.isEmpty else { return }
        let targets = rows.mapValues(view.rect)
        let held = motion.anchor.flatMap { anchor in captured[anchor].flatMap { old in targets[anchor].map { old.frame.minY - $0.minY } } } ?? 0
        for (id, element) in rows {
            guard let target = targets[id]?.offsetBy(dx: 0, dy: held) else { continue }
            let previous = captured[id], entry = policy.entry(of: id, in: motion, captured: previous != nil, hosted: false)
            let start = entry.start(captured: previous?.frame, target: target, offset: motion.enterOffset[id], down: 1)
            let clips = motion.resizes && previous.map { policy.reshapes($0.frame, to: target) && policy.clips(id, in: motion, wasClipping: $0.isClipped, hosted: false) } == true
            surface.moveRow(element, by: (start?.minY ?? target.minY) - target.minY, fades: entry.contains(.fades), from: clips ? previous?.frame.height : nil,
                            duration: policy.duration, curve: policy.curveName)
        }
        for id in motion.fadeOut where rows[id] == nil {
            if let ghost = ghosts[id], let frame = captured[id]?.frame { surface.fade(ghost, as: id, in: frame, duration: policy.duration) }
        }
    }

    private func forget() { (captured, ghosts, pending) = ([:], [:], LoomRowMotionPlan()) }
}

public extension LoomView {
    func pinRows(to source: LoomView?) { surface.pinRows(of: source?.surface) }
    func holdRowPins() { surface.holdRowPins() }
    func releaseRowPins(_ policy: LoomRowMotionPolicy?) { surface.releaseRowPins(duration: policy?.duration ?? 0, timing: .named(policy?.curveName ?? "easeOut")) }

    func slideViewport(by offset: CGFloat, duration: Double, timing: LoomTiming) {
        guard offset != 0 else { return }
        viewportSlide = (LoomHostMotion.now() + duration, timing)
        ([self] + viewportFollowers.live).forEach { $0.slideOn(by: offset, duration, timing) }
    }

    func followViewportSlides(_ follower: LoomHostView) {
        viewportFollowers.insert(follower)
        guard let slide = viewportSlide, slide.end > LoomHostMotion.now() else { return }
        follower.slideOn(by: shownFrame.minY - frame.minY, slide.end - LoomHostMotion.now(), slide.timing)
    }

    func stopFollowingViewportSlides(_ follower: LoomHostView) { viewportFollowers.remove(follower) }
}

private extension LoomHostView {
    func slideOn(by offset: CGFloat, _ duration: Double, _ timing: LoomTiming) {
        let kind: LoomAnimationTiming.Kind
        switch timing {
        case let .named(name): kind = .timing(name)
        case let .bezier(a, b, c, d): kind = .bezier(a, b, c, d)
        }
        slide(from: CGPoint(x: 0, y: shownFrame.minY - frame.minY + offset), LoomAnimationTiming(kind: kind, duration: duration, delay: 0), completion: nil)
    }
}
#endif
