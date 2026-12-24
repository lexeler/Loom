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
        var host: ElementLink?
        var curve: LoomCurve?

        func opacity(at time: Double) -> Double {
            let passed = max(0, time - start)
            return 1 - min(1, max(0, curve?.progress(at: passed) ?? RowMoves.fade.value(at: passed / duration)))
        }
    }

    private struct Lift {
        let link: ElementLink
        let until: Double
    }

    private var moves: [ObjectIdentifier: Move] = [:]
    private var ghosts: [AnyHashable: Ghost] = [:]
    private var lifts: [ObjectIdentifier: Lift] = [:]
    private var queued: [(Double) -> Void] = []
    var pictures: [ObjectIdentifier: FlightPicture] = [:]
    fileprivate static let fade = LoomTimingCurve(.named("easeOut"))

    var isEmpty: Bool { moves.isEmpty && ghosts.isEmpty && lifts.isEmpty && queued.isEmpty }
    var hasLifts: Bool { !lifts.isEmpty }
    func isLifted(_ e: Element) -> Bool { !lifts.isEmpty && lifts[ObjectIdentifier(e)]?.link.element === e }
    func isFading(under host: Element) -> Bool { ghosts.values.contains { $0.host?.element === host } }

    func fade(_ fades: [LoomListFade], along curve: LoomCurve) {
        let taken = pictures
        pictures = [:]
        queued.append { [unowned self] time in
            for fade in fades {
                for part in fade.leaving {
                    guard let picture = taken[ObjectIdentifier(part.element)] else { continue }
                    ghosts[ObjectIdentifier(part.element)] = Ghost(picture: picture, frame: part.frame, start: time, duration: curve.delay + curve.duration, host: fade.host.link, curve: curve)
                }
                for part in fade.coming { add(part, offset: 0, fades: true, height: nil, duration: curve.duration, curve: "easeOut", at: time) }
            }
        }
    }

    func lift(_ parts: [Element], duration: Double) {
        queued.append { [unowned self] time in
            for e in parts { lifts[ObjectIdentifier(e)] = Lift(link: e.link, until: time + duration) }
        }
    }

    func add(_ e: Element, offset: CGFloat, fades: Bool, height: CGFloat?, duration: Double, curve: String, at time: Double) {
        moves[ObjectIdentifier(e)] = Move(link: e.link, start: time, duration: duration, curve: LoomTimingCurve(.named(curve)), offset: offset, fades: fades, height: height)
    }

    func stop(_ e: Element) { moves[ObjectIdentifier(e)] = nil }
    func add(_ picture: FlightPicture, as id: AnyHashable, in frame: CGRect, duration: Double, at time: Double) { ghosts[id] = Ghost(picture: picture, frame: frame, start: time, duration: duration) }
    func removeGhosts(_ ids: Set<AnyHashable>) {
        if !ghosts.isEmpty { ghosts = ghosts.filter { !ids.contains($0.key) } }
    }

    func removeSettled(at time: Double) {
        if !pictures.isEmpty { pictures = [:] }
        guard !isEmpty else { return }
        let starting = queued
        queued = []
        starting.forEach { $0(time) }
        moves = moves.filter { !$0.value.isOver(at: time) }
        ghosts = ghosts.filter { time - $0.value.start < $0.value.duration }
        lifts = lifts.filter { $0.value.link.element != nil && time < $0.value.until }
    }

    func pose(of e: Element, at time: Double) -> (shift: CGFloat, opacity: Double, height: CGFloat?)? {
        guard !moves.isEmpty, let move = moves[ObjectIdentifier(e)], move.link.element === e, !move.isOver(at: time) else { return nil }
        let passed = max(0, time - move.start) / move.duration, left = 1 - CGFloat(move.curve.value(at: passed))
        return (move.offset * left, move.fades ? Self.fade.value(at: passed) : 1, move.height.map { e.frame.height + ($0 - e.frame.height) * left })
    }

    func paint(on canvas: Canvas, at time: Double, under host: Element? = nil) {
        for ghost in ghosts.values where (ghost.host == nil) == (host == nil) && ghost.host?.element === host {
            _ = canvas.opaque(canvas.alpha * ghost.opacity(at: time)).image(ghost.picture.id, ghost.frame, picture: ghost.frame, Radii(), time: 0, tint: nil)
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

    func pictureMovingRows(_ rows: [Element]) {
        for row in rows { painter.rowMoves.pictures[ObjectIdentifier(row)] = FlightPicture.taken(of: row, in: self) }
    }

    func ghost(of row: Element) -> AnyObject? { FlightPicture.taken(of: row, in: self) }
    func removeGhosts(_ ids: Set<AnyHashable>) { painter.rowMoves.removeGhosts(ids) }
    func fade(_ ghost: AnyObject, as id: AnyHashable, in frame: CGRect, duration: Double) {
        guard let picture = ghost as? FlightPicture else { return }
        painter.rowMoves.add(picture, as: id, in: frame, duration: duration, at: clock.now)
        loom_host_redraw()
    }
}
