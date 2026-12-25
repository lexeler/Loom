#if LOOM_CAPTURE
import Foundation
import LoomCore
import LoomRenderer

final class RowsJump: CheckKind {
    static let name = "rows-jump"
    static let tolerance: CGFloat = 1
    private static let containers: Set<NodeKind> = [.vstack, .hstack, .zstack, .list, .scroll, .hscroll, .spacer]

    private struct Key: Hashable {
        let element: ObjectIdentifier
        let name: String
    }

    private var last: [Key: CGPoint] = [:]
    private var moved: Set<Key> = []
    private var pending: [Key: CheckFinding] = [:]

    func see(_ frame: CheckFrame) -> [CheckFinding] {
        var next: [Key: CGPoint] = [:], movedNow: Set<Key> = [], suspects: [Key: CheckFinding] = [:], wrong: [CGPoint] = []
        for item in frame.items {
            let key = Key(element: ObjectIdentifier(item.element), name: item.name)
            next[key] = item.origin
            var off = CGPoint.zero, reported = item.parent.map { wrong[$0] } ?? .zero
            if let before = last[key], !frame.changed.resized, !frame.changed.rows, !frame.changed.animating {
                let gesture = item.scrollers.reduce(CGPoint.zero) { sum, id in
                    let step = frame.changed.scrolled[id] ?? .zero
                    return CGPoint(x: sum.x + step.x, y: sum.y + step.y)
                }
                off = CGPoint(x: Self.excess(item.origin.x - before.x, -gesture.x), y: Self.excess(item.origin.y - before.y, -gesture.y))
                if Self.isFar(off, .zero) { movedNow.insert(key) }
                if Self.isFar(off, reported), Self.isFar(off, .zero), !moved.contains(key), draws(item.element), shows(item, at: before, in: frame) {
                    reported = off
                    suspects[key] = finding(item, before: before, scrolled: gesture, in: frame)
                }
            }
            wrong.append(reported)
        }
        let confirmed = pending.filter { !movedNow.contains($0.key) }.values.sorted { ($0.line, $0.element) < ($1.line, $1.element) }
        (last, moved, pending) = (next, movedNow, suspects)
        return confirmed
    }

    func finish() -> [CheckFinding] {
        defer { (last, moved, pending) = ([:], [], [:]) }
        return pending.values.sorted { ($0.line, $0.element) < ($1.line, $1.element) }
    }

    private func finding(_ item: CheckItem, before: CGPoint, scrolled: CGPoint, in frame: CheckFrame) -> CheckFinding {
        let vertical = abs(item.origin.y - before.y + scrolled.y) >= abs(item.origin.x - before.x + scrolled.x)
        let from = vertical ? before.y : before.x, to = vertical ? item.origin.y : item.origin.x
        return CheckFinding(kind: Self.name, line: item.line, element: item.name, data: frame.data, step: frame.step, frame: frame.index,
                            message: "moves \(Int((to - from).rounded())) pt at once although nothing moved it",
                            values: ["before": Double(from.rounded()), "after": Double(to.rounded()), "scrolled": Double((vertical ? scrolled.y : scrolled.x).rounded())])
    }

    private func draws(_ element: Element) -> Bool {
        !Self.containers.contains(element.kind) || element.style.background != nil || element.style.borderColor != nil
    }

    private func shows(_ item: CheckItem, at before: CGPoint, in frame: CheckFrame) -> Bool {
        let view = CGRect(origin: .zero, size: frame.screen.size)
        return view.intersects(CGRect(origin: before, size: item.size)) || view.intersects(CGRect(origin: item.origin, size: item.size))
    }

    private static func isFar(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) > tolerance || abs(a.y - b.y) > tolerance }

    private static func excess(_ moved: CGFloat, _ asked: CGFloat) -> CGFloat {
        let low = min(0, asked), high = max(0, asked)
        return moved < low ? moved - low : moved > high ? moved - high : 0
    }
}
#endif
