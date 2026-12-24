import CLoomHost
import Foundation
import LoomCore

final class RowMoves {
    private struct Move {
        let link: ElementLink
        let start: Double
        let duration: Double
        let curve: LoomTimingCurve
        let offset: CGFloat
        let fades: Bool
        let height: CGFloat?

        func isOver(at time: Double) -> Bool { link.element == nil || time - start >= duration }
    }

    private struct Ghost {
        let picture: FlightPicture
        let frame: CGRect
        let start: Double
        let duration: Double
    }

    private var moves: [ObjectIdentifier: Move] = [:]
    private var ghosts: [AnyHashable: Ghost] = [:]
    private static let fade = LoomTimingCurve(.named("easeOut"))

    var isEmpty: Bool { moves.isEmpty && ghosts.isEmpty }

    func add(_ e: Element, offset: CGFloat, fades: Bool, height: CGFloat?, duration: Double, curve: String, at time: Double) {
        moves[ObjectIdentifier(e)] = Move(link: e.link, start: time, duration: duration, curve: LoomTimingCurve(.named(curve)), offset: offset, fades: fades, height: height)
    }

    func stop(_ e: Element) { moves[ObjectIdentifier(e)] = nil }
    func add(_ picture: FlightPicture, as id: AnyHashable, in frame: CGRect, duration: Double, at time: Double) { ghosts[id] = Ghost(picture: picture, frame: frame, start: time, duration: duration) }
    func removeGhosts(_ ids: Set<AnyHashable>) {
        if !ghosts.isEmpty { ghosts = ghosts.filter { !ids.contains($0.key) } }
    }

    func removeSettled(at time: Double) {
        guard !isEmpty else { return }
        moves = moves.filter { !$0.value.isOver(at: time) }
        ghosts = ghosts.filter { time - $0.value.start < $0.value.duration }
    }

    func pose(of e: Element, at time: Double) -> (shift: CGFloat, opacity: Double, height: CGFloat?)? {
        guard !moves.isEmpty, let move = moves[ObjectIdentifier(e)], move.link.element === e, !move.isOver(at: time) else { return nil }
        let passed = max(0, time - move.start) / move.duration, left = 1 - CGFloat(move.curve.value(at: passed))
        return (move.offset * left, move.fades ? Self.fade.value(at: passed) : 1, move.height.map { e.frame.height + ($0 - e.frame.height) * left })
    }

    func paint(on canvas: Canvas, at time: Double) {
        for ghost in ghosts.values {
            _ = canvas.opaque(canvas.alpha * (1 - Self.fade.value(at: max(0, time - ghost.start) / ghost.duration))).image(ghost.picture.id, ghost.frame, picture: ghost.frame, Radii(), time: 0, tint: nil)
        }
    }
}

extension Painter {
    func carried(_ e: Element, _ canvas: Canvas, _ draw: (Canvas) -> Void) -> Bool {
        guard carriedRow !== e, let pose = rowMoves.pose(of: e, at: time) else { return false }
        let outer = carriedRow
        carriedRow = e
        defer { carriedRow = outer }
        again(1.0 / 60)
        let moved = canvas.moved(0, Double(pose.shift), opacity: pose.opacity)
        if let height = pose.height { moved.clipping(CGRect(x: e.frame.minX - e.frame.width, y: e.frame.minY, width: e.frame.width * 3, height: height), Radii(), draw) } else { draw(moved) }
        return true
    }
}

extension Screen {
    func shownFrame(of row: Element) -> (frame: CGRect, isClipped: Bool) {
        var frame = window(row).bounds(CGRect(origin: .zero, size: row.frame.size))
        guard let pose = painter.rowMoves.pose(of: row, at: clock.now) else { return (frame, false) }
        frame = CGRect(x: frame.minX, y: frame.minY + pose.shift, width: frame.width, height: pose.height ?? frame.height)
        return (frame, pose.height != nil)
    }

    func moveRow(_ row: Element, by offset: CGFloat, fades: Bool, from height: CGFloat?, duration: Double, curve: String) {
        painter.rowMoves.stop(row)
        guard abs(offset) > 0.25 || fades || height != nil else { return }
        painter.rowMoves.add(row, offset: offset, fades: fades, height: height, duration: duration, curve: curve, at: clock.now)
        loom_host_redraw()
    }

    func ghost(of row: Element) -> AnyObject? { FlightPicture.taken(of: row, in: self) }
    func removeGhosts(_ ids: Set<AnyHashable>) { painter.rowMoves.removeGhosts(ids) }
    func fade(_ ghost: AnyObject, as id: AnyHashable, in frame: CGRect, duration: Double) {
        guard let picture = ghost as? FlightPicture else { return }
        painter.rowMoves.add(picture, as: id, in: frame, duration: duration, at: clock.now)
        loom_host_redraw()
    }
}
