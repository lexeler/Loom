import CLoomBridge
import Foundation

open class RowDrag {
    public enum Fate: UInt8 { case goesOn, reverts, ends }
    public let loop: Element, row: Element, container: Element
    public var drag: ReorderDrag
    public var cancelHold: (() -> Void)?
    private var nextScroll: DispatchWorkItem? { willSet { nextScroll?.cancel() } }
    private let runtime: LoomRuntime
    private var order: [Int]?, slots: [CGRect] = []

    public init?(_ loop: Element, _ row: Element, in runtime: LoomRuntime, down: CGPoint, slot: CGRect) {
        guard let container = row.layoutChildren.first?.layoutParent, let index = loop.reorderIndex(of: row), let range = loop.movableRange(around: index) else { return nil }
        (self.loop, self.row, self.container, self.runtime) = (loop, row, container, runtime)
        drag = ReorderDrag(from: index, range: range, down: down, row: slot, horizontal: container.rowLineIsHorizontal, hold: loop.style.hold,
                           grid: loomRustControls ? loom_row_grid(loop.isLazyGrid, container.kind == .grid, row.layoutChildren.count) : loop.isLazyGrid || container.kind == .grid && row.layoutChildren.count == 1, lazy: loop.isLazy)
    }

    deinit { nextScroll?.cancel() }

    public var isCurrent: Bool {
        if loomRustControls { return loom_row_current(row.parent === loop, loop.reorderIndex(of: row) ?? -1, drag.hole, loop.displayOrder == order, loop.topmostParent === runtime.root) }
        return row.parent === loop && loop.reorderIndex(of: row) == drag.hole && loop.displayOrder == order && loop.topmostParent === runtime.root
    }

    public func fate(isBusy: Bool) -> Fate {
        if loomRustControls { return Fate(rawValue: loom_row_fate(isBusy, isCurrent, drag.phase.rawValue)) ?? .goesOn }
        if isBusy, !drag.isLanding { return .reverts }
        return drag.isActive && !isCurrent ? .ends : .goesOn
    }

    public func lift(at origin: CGPoint) -> Bool {
        order = loop.displayOrder
        guard isCurrent else { return false }
        if !drag.lazy { slots = loop.rowSlots(in: container) }
        drag.lift(at: origin)
        runtime.holdDisplayOrder(for: self)
        return true
    }

    public func hole(at p: CGPoint) -> Int? {
        guard let found = loop.reorderTarget(at: p, moving: row, from: drag.hole, slots: slots, in: container, grid: drag.grid) else { return nil }
        let index = drag.destination(found) { runtime.realize(loop, row: $0)?.isMovableRow == true }
        return index == drag.hole ? nil : index
    }

    public func moveHole(to index: Int) -> Bool {
        guard runtime.moveRow(loop, from: drag.hole, to: index) else { return false }
        drag.moveHole(to: index)
        order = loop.displayOrder
        return true
    }

    public func autoscroll(at p: CGPoint, in frame: CGRect, isResting: Bool) -> CGFloat {
        nextScroll = nil
        let distance = drag.autoscroll(at: p, in: frame)
        return isResting ? LoomAutoscroll.step(past: distance) : distance
    }

    public func scrollOn(_ scroll: @escaping () -> Void) {
        let next = DispatchWorkItem(block: scroll)
        nextScroll = next
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomAutoscroll.interval, execute: next)
    }

    public func land() {
        nextScroll = nil
        drag.land()
    }

    public func finish(emit: Bool) {
        nextScroll = nil
        let moves = loomRustControls ? loom_row_emit(emit, drag.from, drag.hole, isCurrent) : emit && drag.hasMoved && isCurrent
        runtime.releaseDisplayOrder()
        if moves { runtime.performMove(loop, from: drag.from, to: drag.hole) }
    }
}
