import Foundation
import LoomCore

final class LoomRowPins: LoomViewPlugin {
    private struct Placed {
        weak var element: Element?
        let shift: CGFloat
        let resting: LoomSpanPin
        let top: CGFloat
        let leader: String?
    }

    private weak var view: LoomView?
    private var elements: [LoomRowPinEntry] = []
    private var placed: [ObjectIdentifier: Placed] = [:]
    private var rowCache = LoomRowPinRowCache()
    private var held = false
    private var before: (pins: [ObjectIdentifier: Placed], rows: LoomPinRows?, offset: CGFloat, viewport: CGFloat)?
    private var motionSerial = 0
    private var window = LoomRowPinWindow()
    private var announcing = false
    private var heldState = LoomRowPinHeldState()
    private var scrollState = LoomRowPinScrollState()
    private var movedAt: TimeInterval = 0
    private let motion = LoomRowPinMotion()

    init(view: LoomView) { self.view = view }

    var needs: LoomPluginNeeds { [.transforms, .hitMapping] }
    var blocksScrollFastPath: Bool { false }

    func detach(_ view: LoomView) { motion.stopAll() }

    func shift(for element: Element) -> CGFloat? {
        guard element.style.rowPin != .null, view?.rowPinSource != nil else { return nil }
        return placed[ObjectIdentifier(element)]?.shift ?? LoomRowPinPlan.parked
    }

    func nextMotionKey() -> String {
        motionSerial &+= 1
        return "loom.rowPin.move.\(motionSerial)"
    }

    func didRender(_ view: LoomView) {
        LoomRowPinPlan.collect(in: view.runtime.root, into: &elements)
        let live = Set(elements.map { ObjectIdentifier($0.element) })
        placed = placed.filter { live.contains($0.key) && $0.value.element != nil }
        place()
    }

    func sourceChanged() {
        placed = [:]
        for (element, _, _) in elements { view?.refreshTransform(element) }
        rowsChanged()
    }

    func rowsChanged() {
        rowCache.reset()
        place()
    }

    func hold() {
        guard before == nil else { return }
        let source = view?.rowPinSource, scroll = source?.firstScroll()
        before = (placed, source.flatMap { source in scroll.flatMap { rowCache.rows(of: $0, in: source.runtime) } }, scroll?.scrollOffset.y ?? 0, scroll?.frame.height ?? 0)
        held = true
    }

    func release(duration: Double, animate: (Element, [CGFloat], [CGFloat]) -> Void) {
        let old = before
        held = false
        place()
        before = nil
        guard let old, duration > 0, view?.window != nil else { return }
        for (element, spec, _) in elements {
            let id = ObjectIdentifier(element), known = old.pins[id]
            guard let end = placed[id],
                  let motion = end.resting.release(from: known?.resting, rows: old.rows, spec: spec, height: end.resting.height, viewport: old.viewport, offset: old.offset, previousTop: known?.top, to: end.top) else { continue }
            animate(element, motion.values, motion.progress)
        }
        view?.pluginMovedLayers()
    }

    func place() {
        guard !held, let view, let source = view.rowPinSource, let scroll = source.firstScroll(), let rows = rowCache.rows(of: scroll, in: source.runtime) else { return }
        let offset = scroll.scrollOffset.y
        if !announcing, view.runtime.hasHandler("rowPinRows"), let near = window.moved(over: rows, at: offset, viewport: scroll.frame.height) {
            announcing = true
            view.runtime.handle("rowPinRows", [.int(near.lowerBound), .int(near.upperBound)])
            view.updateNow()
            announcing = false
        }
        let origin = scroll.rowPinTop + scroll.frame.minY
        let plan = LoomRowPinPlan(elements.map { ($0.spec, $0.element.frame.height) }, rows: rows, viewport: scroll.frame.height)
        var now: [String: Bool] = [:]
        var moved = false
        motion.place(in: view, source: source, scroll: scroll) { scale, glide in
            for (index, item) in plan.items.enumerated() {
                guard let item else { continue }
                let (element, spec, own) = elements[index]
                let id = ObjectIdentifier(element)
                let placement = plan.placement(item, at: offset, scale: scale, heldAlong: [offset] + (glide?.offsets ?? []).map { offset + $0 }, awayAt: offset)
                let top = placement.top
                let shift = plan.shift(placement, origin: origin, own: own, rowTop: element.frame.minY)
                if let away = placement.heldAway { now[spec.id] = away }
                let previous = placed[id]
                let leader = placement.leader.map { elements[$0].spec.id }
                placed[id] = Placed(element: element, shift: shift, resting: item.pin.placed(at: offset), top: top - offset, leader: leader)
                if previous?.shift != shift {
                    view.refreshTransform(element)
                    moved = true
                }
                var hop: CGFloat?
                if before == nil, let previous, let old = previous.leader, let leader, old != leader, view.window != nil {
                    let distance = previous.top - top + offset
                    if abs(distance) > 0.25 { hop = distance }
                }
                motion.apply(to: element, in: view, shift: shift, hop: hop, key: nextMotionKey(), glide: glide) { path in
                    plan.glide(item, times: path.times, offsets: path.offsets, from: offset)
                }
            }
        }
        if moved { view.pluginMovedLayers() }
        if LoomRowPinHeldState.report(heldState.update(now), to: view.runtime) { view.updateIfPending() }
    }

    func scrolled() {
        place()
        guard let view, let source = view.rowPinSource, let scroll = source.firstScroll(), let rows = rowCache.rows(of: scroll, in: source.runtime) else { return }
        guard let change = scrollState.moved(to: LoomRowPinScrollView(scroll: scroll, rows: rows), handler: view.runtime.hasHandler("rowPinScroll")) else { return }
        movedAt = LoomHostClock.now
        if change.starts {
            tell(view, moving: true)
            settle(after: LoomRowPinScrollState.rest)
        }
    }

    private func settle(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let view = self.view else { return }
            let left = self.movedAt + LoomRowPinScrollState.rest - LoomHostClock.now
            if left > 0.001 { return self.settle(after: left) }
            guard self.scrollState.rested() else { return }
            self.tell(view, moving: false)
        }
    }

    private func tell(_ view: LoomView, moving: Bool) {
        view.runtime.handle("rowPinScroll", [.bool(moving)])
        view.updateIfPending()
    }
}

struct LoomRowPinFollower {
    weak var view: LoomView?
}

extension LoomView {
    private var rowPins: LoomRowPins? { plugin(LoomRowPins.self) }

    public func pinRows(to source: LoomView?) {
        guard rowPinSource !== source else { return }
        if let old = rowPinSource {
            if let observer = rowPinObserver { old.removeScrollObserver(observer) }
            old.rowPinFollowers.removeAll { $0.view == nil || $0.view === self }
        }
        rowPinSource = source
        rowPinObserver = source?.addScrollObserver { [weak self] _ in self?.rowPins?.scrolled() }
        source?.rowPinFollowers.append(LoomRowPinFollower(view: self))
        rowPins?.sourceChanged()
    }

    public func holdRowPins() { rowPins?.hold() }

    func notePinnedRowsRendered() {
        for follower in rowPinFollowers { follower.view?.rowPins?.rowsChanged() }
    }

    func notePinnedRowsGlide() {
        for follower in rowPinFollowers { follower.view?.rowPins?.place() }
    }
}
