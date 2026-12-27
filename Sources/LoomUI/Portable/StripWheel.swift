import CLoomBridge
import Foundation
import LoomBridge
import LoomCore
struct LoomStripWheel<Event: LoomInputEvent> {
    private(set) var buffered: [Event] = []
    private weak var strip: Element?
    private var isLatched = false, isUndecided = false
    private var router: LoomBridgeObject?
    mutating func target(of event: Event, releasing released: inout [Event], strip find: () -> Element?) -> Element? {
        let phase = event.eventPhase, momentum = event.eventMomentum
        if loomRustControls {
            if router == nil { router = try? LoomBridgeObject(loom_horizontal_open(false)) }
            guard let id = router?.id else { return nil }
            let p = UInt64(phase.rawValue), m = UInt64(momentum.rawValue)
            let e = loom_horizontal_lookup(id, p, m, strip != nil) ? find() : strip
            let r = loom_horizontal_turn(id, .init(x: event.scrollingDeltaX, y: event.scrollingDeltaY, offset: Double(e?.scrollPosition ?? 0), limit: Double(e?.furthestScrollOffset ?? 0),
                phase: p, momentum: m, precise: event.hasPreciseScrollingDeltas, shift: false, present: e != nil, rendered: e?.rendered ?? false, horizontal: e?.style.stripWheel ?? false,
                passes: e?.style.stripPassesWheel ?? false, rtl: e?.rightToLeft ?? false, pager: e?.isPager ?? false))
            if r.reset { released = r.release ? buffered : [] }
            if r.clear { buffered.removeAll() }
            if r.hold { buffered.append(event) }
            strip = r.keep ? e : nil
            return r.target ? e : nil
        }
        if phase.contains(.began) || phase.contains(.mayBegin) {
            let continues = isUndecided && phase.contains(.began) && !buffered.isEmpty
            isLatched = true; strip = find()
            isUndecided = strip?.style.stripWheel == true
            if !continues || !isUndecided { buffered.removeAll() }
            released.removeAll(); return decide(event, releasing: &released)
        }
        if phase.isEmpty && momentum.isEmpty { unlatch() }
        guard isLatched else { return find().flatMap { $0.takesStripWheel(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas, phaseIsEmpty: phase.isEmpty) ? $0 : nil } }
        let target = decide(event, releasing: &released)
        if momentum.contains(.ended) || phase.contains(.cancelled) { unlatch() }
        guard let target, target.rendered, target.contentSize.width > target.frame.width else { return nil }
        return target
    }

    private mutating func decide(_ event: Event, releasing released: inout [Event]) -> Element? {
        guard let strip else { return nil }
        guard isUndecided else { return strip }
        guard event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 else { buffered.append(event); return strip }
        isUndecided = false
        guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else {
            self.strip = nil; released = buffered
            buffered.removeAll(); return nil
        }
        buffered.removeAll(); return strip
    }

    private mutating func unlatch() { (isLatched, strip, isUndecided) = (false, nil, false); buffered.removeAll() }
}
