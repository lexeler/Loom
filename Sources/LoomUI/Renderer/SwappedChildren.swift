import CLoomHost
import Foundation
import LoomCore

final class SwappedChildren {
    private var link: ElementLink
    private var turn = 0
    private var children: [(Element, CGPoint)] = []
    private(set) var shown: LaidLook?
    private(set) var old: (look: LaidLook, picture: FlightPicture, swap: LoomChildSwap)?
    var videos: [ObjectIdentifier: FlightPicture] = [:]
    var isDue = false
    var range: (start: UInt64, end: UInt64, area: Area)?

    init(_ e: Element) { link = e.link }

    func finished(in root: Element, at time: Double) -> Bool {
        if old?.swap.isRunning(at: time) != true || link.element?.isShown(in: root) != true { old = nil }
        return old == nil
    }

    func entrance(of e: Element, turn: Int, at time: Double) -> LoomSwapMove.Pose? {
        let starts = isDue && turn <= self.turn + 1 && link === e.link
        let swap = starts ? LoomChildSwap(e.style.contentTransition, animation: e.style.animation, rightToLeft: e.rightToLeft, interruptsFlip: old?.swap.flips == true, at: time) : old?.swap
        guard let swap, !swap.flips, swap.isRunning(at: time) else { return nil }
        return swap.move.poses(at: swap.progress(at: time), across: e.layerFrame.size).new
    }

    func follow(_ e: Element, _ look: LaidLook, turn: Int, at time: Double, reduced: Bool, capture: ([(Element, CGPoint)], Canvas, Area) -> Void) {
        guard turn != self.turn || link !== e.link else { return }
        let follows = turn == self.turn + 1 && link === e.link && !reduced
        (self.turn, link) = (turn, e.link)
        if !follows || old?.swap.isRunning(at: time) == false { old = nil }
        let next = e.layoutChildren.filter { !$0.isLazy }
        defer { (children, shown, range, videos, isDue) = (next.map { ($0, $0.layerFrame.origin) }, look, nil, [:], false) }
        guard follows, let shown, !children.elementsEqual(next, by: { $0.0 === $1 }) else { return }
        let present = Set(next.map(ObjectIdentifier.init))
        guard children.contains(where: { !present.contains(ObjectIdentifier($0.0)) }) else { return }
        let flips = old?.swap.flips == true
        old = nil
        guard let swap = LoomChildSwap(e.style.contentTransition, animation: e.style.animation, rightToLeft: e.rightToLeft, interruptsFlip: flips, at: time) else { return }
        let picture = FlightPicture(loom_image_create()), size = shown.rest.frame.size
        if let range, loom_snapshot_previous(picture.id, range.start, range.end, Float(range.area.left), Float(range.area.top), Float(range.area.width), Float(range.area.height)) {
            old = (shown, picture, swap)
        } else {
            loom_snapshot_begin()
            capture(children, Canvas(), Area(CGRect(origin: .zero, size: size)))
            if loom_snapshot_children(picture.id, Float(size.width), Float(size.height)) { old = (shown, picture, swap) }
        }
    }
}
