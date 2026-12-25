import CLoomHost
import Foundation
import LoomCore

extension Screen {
    var pointerCursorKind: UInt32 { shownCursors.first ?? 0 }

    private var shownCursors: [UInt32] { underPointer.flatMap(\.shownCursors) + [shownCursor ?? nil].compactMap { $0 } }

    var tooltip: (text: String, at: CGPoint)? {
        if let drag = painter.textDrag, drag.isActive { return (drag.label, placement.apply(drag.pointer)) }
        if let tip = tooltips.current(in: runtime.root) { return (tip.text, placement.apply(tip.at)) }
        return underPointer.lazy.filter(isNested).compactMap(\.tooltip).first ?? nested.values.lazy.compactMap(\.tooltip).first
    }

    func dismissTooltips() {
        tooltips.dismiss()
        underPointer.forEach { $0.dismissTooltips() }
    }

    func hideTooltips() {
        tooltips.dismiss()
        for child in nested.values { child.hideTooltips() }
    }

    func isNested(_ screen: Screen) -> Bool { screen.hostElement.map { nested[Painter.source($0)] === screen } == true }

    var underPointer: [Screen] { [hoveredChild].compactMap { $0 } + hoveredHolders }

    func forget(_ screens: [Screen]) {
        if screens.contains(where: { $0 === hoveredChild }) { hoveredChild = nil }
        hoveredHolders.removeAll { holder in screens.contains { $0 === holder } }
    }

    func holders(of child: Screen) -> [Screen] { sequence(first: child) { $0.holdingScreen?() }.dropFirst().filter(isNested) }

    func enterChild(_ child: Screen, at p: CGPoint) {
        let front = hoveredChild, holders = holders(of: child)
        exitChildren(at: p) { screen in screen !== child && !holders.contains { $0 === screen } }
        if front !== child { hover(nil, leavingAt: p) }
        (hoveredChild, hoveredHolders, childPointer) = (child, holders, p)
        if let front, holders.contains(where: { $0 === front }) { front.stopInput(at: front.local(p), whileScrolling: holdsWheel(front, at: p)) }
    }

    func hoverAround(_ p: CGPoint, cause: LoomHoverHandler.Cause = .move) {
        for holder in hoveredHolders { holder.hover(holder.local(p), cause: cause, redraws: false) }
    }

    private var aimsTooltip: Bool { tooltips.isAimed || hoveredChild?.aimsTooltip == true }

    var isTooltipTaken: Bool {
        guard let parent, let place = parent.hoveredHolders.firstIndex(where: { $0 === self }) else { return false }
        return parent.underPointer.prefix(place + 1).contains(where: \.aimsTooltip)
    }

    func exitChildren(at point: CGPoint?, where leaves: (Screen) -> Bool = { _ in true }) {
        let left = underPointer.filter(leaves)
        forget(left)
        for child in left {
            if let point, let host = child.hostElement, LoomLazyAnchor.isAttached(host, in: runtime) {
                child.exit(at: child.local(point), whileScrolling: holdsWheel(child, at: point))
            } else {
                child.exit()
            }
        }
    }

    public func exit(at point: CGPoint? = nil, whileScrolling: Bool = false) {
        stopInput(at: point, whileScrolling: whileScrolling)
        hover(nil, leavingAt: point)
        if let menu = hostMenu {
            menu.leave()
            loom_host_redraw()
        }
    }

    private func stopInput(at point: CGPoint?, whileScrolling: Bool) {
        exitChildren(at: point)
        if !whileScrolling {
            endScrollRoute(.cancelled)
            scrollRouter.reset()
            titleWheel = TitleWheel()
            painter.swipes.lift(cancelled: true)
        }
        painter.presses.track(inside: false, at: clock.now)
        painter.leftPress = painter.pressed
        painter.ripples.end(at: clock.now)
    }

    func hoverAfterScroll(_ p: CGPoint) {
        parent?.movesUnderPointer = true
        if let parent, parent.hoveredChild !== self { return parent.pressedChild == nil && parent.hoveredHolders.contains { $0 === self } ? hover(p) : () }
        if let child = child(p) {
            enterChild(child, at: p)
            let moved = movesUnderPointer
            child.hoverAfterScroll(child.local(p))
            movesUnderPointer = moved
            hoverAround(p, cause: .content)
        } else {
            exitChildren(at: p)
            hover(p)
        }
    }

    func pressSecondary(at p: CGPoint) {
        if !usesSecondary(at: p) { passSecondary() }
    }

    public func opensMenu(at p: CGPoint) -> Bool? {
        menuPoint = p
        return usesSecondary(at: p)
    }

    private func usesSecondary(at p: CGPoint) -> Bool {
        guard menu(p) else { return false }
        parent?.underPointer.filter { $0 !== self }.forEach { $0.painter.selection = nil }
        return true
    }
}
