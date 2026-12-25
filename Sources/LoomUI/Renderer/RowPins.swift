import CLoomHost
import Foundation
import LoomCore

final class RowPins {
    private struct Move {
        let start: Double
        let duration: Double
        let curve: LoomTimingCurve
        let progress: [CGFloat]
        let values: [CGFloat]

        func value(at time: Double) -> CGFloat {
            let now = CGFloat(curve.value(at: (time - start) / duration))
            let next = max(1, progress.firstIndex { $0 > now } ?? progress.count - 1), last = next - 1
            return values[last] + (values[next] - values[last]) * (now - progress[last]) / (progress[next] - progress[last])
        }
    }

    private struct Placed {
        weak var element: Element?
        var shift: CGFloat
        var resting: LoomSpanPin
        var top: CGFloat
        var leader: String?
        var moves: [Move] = []
    }

    private static let hop = 0.35

    private weak var source: Screen?
    private var elements: [LoomRowPinEntry] = []
    private var placed: [ObjectIdentifier: Placed] = [:]
    private var rowCache = LoomRowPinRowCache()
    private var before: (pins: [ObjectIdentifier: Placed], rows: LoomPinRows?, offset: CGFloat, viewport: CGFloat)?
    private var release: (duration: Double, timing: LoomTiming)?
    private var window = LoomRowPinWindow()
    private var heldState = LoomRowPinHeldState()
    private var scrollState = LoomRowPinScrollState()
    private var seen: LoomRowPinScrollView?
    private(set) var moved = false
    private var cancelRest: () -> Void = {}

    var isFollowing: Bool { source != nil }
    var lags: Bool { source != nil && seen != list.map { LoomRowPinScrollView(scroll: $0.scroll, rows: $0.rows) } }

    func shift(of e: Element) -> CGFloat? {
        guard source != nil, e.style.rowPin != .null else { return nil }
        return placed[ObjectIdentifier(e)]?.shift ?? LoomRowPinPlan.parked
    }

    func pose(of e: Element, at time: Double) -> (shift: CGFloat, moves: Bool)? {
        guard let shift = shift(of: e) else { return nil }
        let moves = placed[ObjectIdentifier(e)]?.moves.filter { time < $0.start + $0.duration } ?? []
        return (moves.reduce(shift) { $0 + $1.value(at: time) }, !moves.isEmpty)
    }

    func follow(_ source: Screen?) {
        guard self.source !== source else { return }
        (self.source, placed) = (source, [:])
        rowCache.reset()
        scrollState.reset()
    }

    func hold() {
        release = nil
        guard before == nil else { return }
        let list = list
        before = (placed, list?.rows, list?.scroll.scrollOffset.y ?? 0, list?.scroll.frame.height ?? 0)
    }

    func letGo(duration: Double, timing: LoomTiming) {
        if before != nil { release = (duration, timing) }
    }

    func update(_ screen: Screen) {
        moved = false
        for pass in 0...4 {
            guard place(screen), pass < 4 else { return }
            screen.layOut()
        }
    }

    private func place(_ screen: Screen) -> Bool {
        LoomRowPinPlan.collect(in: screen.runtime.root, into: &elements)
        placed = placed.filter { $0.value.element != nil }
        let list = list
        seen = list.map { LoomRowPinScrollView(scroll: $0.scroll, rows: $0.rows) }
        guard let source, let (scroll, rows) = list else { return false }
        guard before == nil || release != nil else { return noteScroll(LoomRowPinScrollView(scroll: scroll, rows: rows), screen) }
        let runtime = screen.runtime, time = screen.clock.advanced, offset = scroll.scrollOffset.y, viewport = scroll.frame.height
        let way = source.scrollActions.way(of: scroll, from: time), end = way.last ?? offset
        if runtime.hasHandler("rowPinRows"), let near = window.moved(over: rows, at: end, viewport: viewport) {
            return runtime.handle("rowPinRows", [.int(near.lowerBound), .int(near.upperBound)])
        }
        let origin = scroll.rowPinTop + scroll.frame.minY, scale = CGFloat(screen.scale)
        let plan = LoomRowPinPlan(elements.map { ($0.spec, $0.element.frame.height) }, rows: rows, viewport: viewport)
        var now: [String: Bool] = [:]
        for (index, item) in plan.items.enumerated() {
            guard let item else { continue }
            let (element, spec, own) = elements[index], id = ObjectIdentifier(element), previous = placed[id]
            let placement = plan.placement(item, at: offset, scale: scale, heldAlong: way.isEmpty ? [offset] : way, awayAt: end)
            if let away = placement.heldAway { now[spec.id] = away }
            var pin = Placed(element: element, shift: plan.shift(placement, origin: origin, own: own, rowTop: element.frame.minY), resting: item.pin.placed(at: offset),
                             top: placement.top - offset, leader: placement.leader.map { elements[$0].spec.id }, moves: previous?.moves.filter { time < $0.start + $0.duration } ?? [])
            if before == nil, !screen.reducesMotion, let previous, let old = previous.leader, let leader = pin.leader, old != leader, abs(previous.top - pin.top) > 0.25 {
                pin.moves.append(Move(start: time, duration: Self.hop, curve: LoomTimingCurve(LoomRevealMotion.far), progress: [0, 1], values: [previous.top - pin.top, 0]))
            }
            moved = moved || previous?.shift != pin.shift
            placed[id] = pin
        }
        if let before, let release {
            (self.before, self.release) = (nil, nil)
            if release.duration > 0, !screen.reducesMotion { move(from: before, release.duration, LoomTimingCurve(release.timing), at: time) }
        }
        let reported = LoomRowPinHeldState.report(heldState.update(now), to: runtime)
        return noteScroll(LoomRowPinScrollView(scroll: scroll, rows: rows), screen) || reported
    }

    private func move(from old: (pins: [ObjectIdentifier: Placed], rows: LoomPinRows?, offset: CGFloat, viewport: CGFloat), _ duration: Double, _ curve: LoomTimingCurve, at time: Double) {
        for (element, spec, _) in elements {
            let id = ObjectIdentifier(element), known = old.pins[id]
            guard let end = placed[id],
                  let motion = end.resting.release(from: known?.resting, rows: old.rows, spec: spec, height: end.resting.height, viewport: old.viewport, offset: old.offset, previousTop: known?.top, to: end.top) else { continue }
            placed[id]?.moves.append(Move(start: time, duration: duration, curve: curve, progress: motion.progress, values: motion.values))
        }
    }

    private func noteScroll(_ now: LoomRowPinScrollView, _ screen: Screen) -> Bool {
        guard let change = scrollState.moved(to: now, handler: screen.runtime.hasHandler("rowPinScroll")) else { return false }
        cancelRest()
        cancelRest = screen.clock.schedule(LoomRowPinScrollState.rest) { [weak self, weak screen] in
            _ = self?.scrollState.rested()
            screen?.runtime.handle("rowPinScroll", [.bool(false)])
        }
        guard change.starts else { return false }
        return screen.runtime.handle("rowPinScroll", [.bool(true)])
    }

    private var list: (scroll: Element, rows: LoomPinRows)? {
        guard let runtime = source?.runtime, let scroll = runtime.root.firstScrollDescendant else { return nil }
        return rowCache.rows(of: scroll, in: runtime).map { (scroll: scroll, rows: $0) }
    }
}

extension Screen {
    func pinRows(to source: Screen?) {
        painter.rowPins?.follow(source)
        loom_host_redraw()
    }

    public func holdRowPins() { painter.rowPins?.hold() }

    public func releaseRowPins(duration: Double = 0, timing: LoomTiming = .named("easeOut")) {
        painter.rowPins?.letGo(duration: duration, timing: timing)
        loom_host_redraw()
    }
}
