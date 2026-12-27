import CLoomBridge
import Foundation
import LoomGeometry

public enum LoomSelectionShapeModel {
    public enum Segment: Equatable {
        case move(CGPoint), line(CGPoint)
        case arc(corner: CGPoint, next: CGPoint, radius: CGFloat)
        case close
    }

    private static func marks(_ kind: UInt8, _ rects: [LoomControlRect], _ a: CGFloat = 0, _ b: CGFloat = 0) -> ArraySlice<LoomSelectionMark> {
        let capacity = kind == 1 ? 4 * rects.count : rects.count + 2
        var output = Array(repeating: LoomSelectionMark(), count: capacity)
        let count = loom_selection_marks(kind, rects, rects.count, a, b, &output, capacity)
        return output.prefix(count)
    }

    public static func radius(lineHeight: CGFloat) -> CGFloat {
        if loomRustControls { return loom_selection_radius(lineHeight) }
        guard lineHeight.isFinite, lineHeight > 0 else { return 0 }
        return min(lineHeight * 0.25, lineHeight / 2)
    }

    public static func band(baseline: CGFloat, lineHeight: CGFloat, metrics: LoomLineMetrics) -> (y: CGFloat, height: CGFloat) {
        if loomRustControls {
            let r = loom_selection_band(baseline, lineHeight, metrics.descent, metrics.leading)
            return (r.y, r.height)
        }
        return (baseline - lineHeight + lineHeight * 0.12, lineHeight + ceil(metrics.descent - metrics.leading))
    }

    public static func groups(_ rects: [CGRect], minWidth: CGFloat = 2) -> [[CGRect]] {
        if loomRustControls {
            return marks(0, rects.map(LoomControlRect.init), minWidth).reduce(into: [[CGRect]]()) { groups, mark in
                if mark.kind == 1 { groups.append([]) }
                let r = mark.rect
                groups[groups.count - 1].append(CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
            }
        }
        let sorted = rects.compactMap { r -> CGRect? in
            var s = r.standardized
            guard !s.isNull, s.minX.isFinite, s.minY.isFinite, s.maxX.isFinite, s.maxY.isFinite, s.height > 0 else { return nil }
            if s.width < minWidth { s.size.width = minWidth }
            return s
        }.sorted { $0.midY < $1.midY }
        var groups: [[CGRect]] = []
        for r in sorted {
            var r = r
            if var a = groups.last?.last, r.minY - a.maxY <= min(a.height, r.height) * 0.5,
               r.minX < a.maxX, r.maxX > a.minX, r.midY > a.midY {
                let m = min(max((a.maxY + r.minY) / 2, a.midY), r.midY)
                a.size.height = m - a.minY
                r.size.height = r.maxY - m
                r.origin.y = m
                let index = groups.count - 1, line = groups[index].count - 1
                groups[index][line] = a
                groups[index].append(r)
            } else { groups.append([r]) }
        }
        return groups
    }

    public static func outline(_ group: [CGRect]) -> [CGPoint] {
        if loomRustControls { return marks(1, group.map(LoomControlRect.init)).map { CGPoint(x: $0.rect.x, y: $0.rect.y) } }
        var raw: [CGPoint] = []
        raw.reserveCapacity(group.count * 4)
        for r in group {
            raw += [CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY)]
        }
        for r in group.reversed() {
            raw += [CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY)]
        }
        var points: [CGPoint] = []
        for p in raw where points.last.map({ abs($0.x - p.x) > 0.001 || abs($0.y - p.y) > 0.001 }) ?? true {
            points.append(p)
        }
        if points.count > 1, let f = points.first, let l = points.last, abs(f.x - l.x) <= 0.001, abs(f.y - l.y) <= 0.001 {
            points.removeLast()
        }
        var changed = true
        while changed, points.count > 3 {
            changed = false
            var i = 0
            while i < points.count, points.count > 3 {
                let a = points[(i + points.count - 1) % points.count], b = points[i], c = points[(i + 1) % points.count]
                let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
                if abs(cross) <= 0.0001 { points.remove(at: i); changed = true }
                else { i += 1 }
            }
        }
        return points
    }

    public static func segments(_ points: [CGPoint], outerRadius: CGFloat, innerRadius: CGFloat) -> [Segment] {
        if loomRustControls {
            return marks(2, points.map { .init(x: $0.x, y: $0.y, width: 0, height: 0) }, outerRadius, innerRadius).map { mark in
                let r = mark.rect, point = CGPoint(x: r.x, y: r.y)
                switch mark.kind {
                case 0: return .move(point)
                case 1: return .line(point)
                case 2: return .arc(corner: point, next: CGPoint(x: r.width, y: r.height), radius: mark.radius)
                default: return .close
                }
            }
        }
        let n = points.count
        guard n >= 3 else { return [] }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }
        var out: [Segment] = []
        out.reserveCapacity(n + 2)
        let last = points[n - 1], first = points[0]
        out.append(.move(CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2)))
        for i in 0..<n {
            let prev = points[(i + n - 1) % n], p = points[i], next = points[(i + 1) % n]
            let turn = (p.x - prev.x) * (next.y - p.y) - (p.y - prev.y) * (next.x - p.x)
            let radius = turn > 0 ? outerRadius : innerRadius
            let r = min(radius, distance(prev, p) / 2, distance(p, next) / 2)
            out.append(r > 0.01 ? .arc(corner: p, next: next, radius: r) : .line(p))
        }
        out.append(.close)
        return out
    }

    public static func segments(_ rects: [CGRect], radius: CGFloat) -> [Segment] {
        groups(rects).flatMap { segments(outline($0), outerRadius: radius, innerRadius: radius) }
    }

    public static func lineRects(_ lines: [(frame: CGRect, flush: CGFloat)], width: CGFloat, join: CGFloat,
                                 padding: (side: CGFloat, top: CGFloat, bottom: CGFloat) = (0, 0, 0)) -> [CGRect] {
        var spans = lines.map { $0.frame.width }
        for index in lines.indices.sorted(by: { spans[$0] > spans[$1] }) {
            let span = spans[index]
            for other in [index - 1, index + 1] where spans.indices.contains(other) && span > spans[other] && span - spans[other] < join {
                spans[other] = span
            }
        }
        return zip(lines, spans).map { line, span in
            let centered = line.flush == 0.5
            let x = centered ? floor((width - span) / 2) : (line.flush == 1 ? width - span : line.frame.minX) - padding.side
            return CGRect(x: x, y: line.frame.minY - padding.top, width: span + padding.side * (centered ? 4 : 2),
                          height: line.frame.height + padding.top + padding.bottom)
        }
    }
}
