import CLoomBridge
import Foundation
import LoomBridge
import LoomCore
protocol LoomSegmentsWheelTarget: AnyObject {
    var maximumScrollOffset: CGFloat { get }
    func scrollWheel(deltaX: CGFloat, deltaY: CGFloat, shift: Bool) -> Bool
}

struct LoomSegmentsWheel<Event: LoomInputEvent> {
    enum Route { case consumed, passes(earlier: [Event]) }
    private struct Latch {
        weak var target: LoomSegmentsWheelTarget?
        var wheel = LoomWheelAxis()
        var buffered: [Event] = []
    }

    private var latch: Latch?, router: LoomBridgeObject?, held: [Event] = []
    private weak var owner: LoomSegmentsWheelTarget?
    var isLatched: Bool { loomRustControls ? owner != nil : latch?.target != nil }

    mutating func route(_ event: Event, target: () -> LoomSegmentsWheelTarget?) -> Route {
        let phase = event.eventPhase, momentum = event.eventMomentum
        if loomRustControls {
            if router == nil { router = try? LoomBridgeObject(loom_horizontal_open(true)) }
            guard let id = router?.id else { return .passes(earlier: []) }
            let p = UInt64(phase.rawValue), m = UInt64(momentum.rawValue)
            let layer = loom_horizontal_lookup(id, p, m, owner != nil) ? target() : owner
            let r = loom_horizontal_turn(id, .init(x: event.scrollingDeltaX, y: event.scrollingDeltaY, offset: 0, limit: Double(layer?.maximumScrollOffset ?? 0), phase: p, momentum: m,
                precise: event.hasPreciseScrollingDeltas, shift: event.eventModifiers.contains(.shift), present: layer != nil, rendered: false, horizontal: false, passes: false, rtl: false, pager: false))
            let earlier = r.release ? held : []
            if r.clear { held.removeAll() }
            if r.hold { held.append(event) }
            owner = r.keep ? layer : nil
            if r.scroll, layer?.scrollWheel(deltaX: r.x, deltaY: r.y, shift: r.shift) != true, r.check { return .passes(earlier: []) }
            return r.target ? .consumed : .passes(earlier: earlier)
        }
        if phase.isEmpty && momentum.isEmpty {
            latch = nil
            return target()?.scrollWheel(deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY, shift: event.eventModifiers.contains(.shift)) == true ? .consumed : .passes(earlier: [])
        }
        if phase.contains(.began) || phase.contains(.mayBegin) {
            let continues = phase.contains(.began) && latch?.wheel.axis == nil && isLatched
            if !continues { latch = target().flatMap { $0.maximumScrollOffset > 0 ? Latch(target: $0) : nil } }
        }
        guard var current = latch, let layer = current.target else { latch = nil; return .passes(earlier: []) }
        defer { latch = momentum.contains(.ended) || phase.contains(.cancelled) ? nil : current }
        return advance(&current, on: layer, with: event, ended: phase.contains(.ended) || phase.contains(.cancelled) || !momentum.isEmpty)
    }

    private func advance(_ latch: inout Latch, on target: LoomSegmentsWheelTarget, with event: Event, ended: Bool) -> Route {
        if latch.wheel.axis == nil { latch.buffered.append(event) }
        guard let move = latch.wheel.move(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, ended: ended) else { return .consumed }
        let earlier = latch.buffered.dropLast(); latch.buffered = []
        guard move.axis == .horizontal else { return .passes(earlier: Array(earlier)) }
        _ = target.scrollWheel(deltaX: move.distance, deltaY: 0, shift: false); return .consumed
    }
}
