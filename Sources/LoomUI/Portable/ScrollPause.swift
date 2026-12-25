import Foundation
import LoomCore

extension Element {
    var isAtBottom: Bool { scrollOffset.y >= maxScrollOffset - LoomScrollNavigationPlan.settleTolerance }

    func reachableOffset(_ y: CGFloat) -> CGFloat { min(max(0, y), maxScrollOffset) }

    func settleScroll(at y: CGFloat) {
        scrollOffset.y = y
        sticksToBottom = isAtBottom
    }

    func moveScroll(by dy: CGFloat) -> Bool {
        let y = reachableOffset(scrollOffset.y + dy)
        guard y != scrollOffset.y else { return false }
        settleScroll(at: y)
        return true
    }

    func moveStrip(by dx: CGFloat) -> Bool {
        let x = stripOffset(movedBy: dx)
        guard x != scrollOffset.x else { return false }
        scrollOffset.x = x
        return true
    }
}

struct LoomCaughtScroll {
    let offset: CGFloat
    let overshoot: CGFloat?

    init(_ scroll: Element, residual: CGFloat) {
        let shown = scroll.scrollOffset.y + residual
        offset = scroll.reachableOffset(shown)
        overshoot = abs(shown - offset) > 0.01 ? offset - shown : nil
    }
}

struct LoomPausedScroll {
    enum Next: Equatable {
        case stay
        case jump(to: CGFloat)
        case fly(to: CGFloat, duration: Double)
    }

    let scroll: Element
    let endsAtBottom: Bool
    let target: CGFloat
    let end: Double
    let pausedAt: CGFloat

    init(_ scroll: Element, endsAtBottom: Bool, target: CGFloat, end: Double) {
        self.scroll = scroll
        self.endsAtBottom = endsAtBottom
        self.target = target
        self.end = end
        pausedAt = scroll.scrollOffset.y
    }

    var destination: CGFloat {
        endsAtBottom ? scroll.maxScrollOffset : scroll.reachableOffset(target + (scroll.scrollOffset.y - pausedAt))
    }

    func next(at now: Double) -> Next {
        let destination = destination
        guard abs(destination - scroll.scrollOffset.y) > 0.01 else { return .stay }
        let remaining = end - now
        return remaining > 0.001 ? .fly(to: destination, duration: remaining) : .jump(to: destination)
    }

    func settle() {
        scroll.sticksToBottom = endsAtBottom || scroll.isAtBottom
    }
}
