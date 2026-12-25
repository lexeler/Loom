import Foundation
import LoomCore

enum LoomRowSearch {
    static func first(atOrAfter y: CGFloat, in offsets: [CGFloat]) -> Int {
        var a = 0, b = offsets.count
        while a < b {
            let m = (a + b) / 2
            if offsets[m] < y { a = m + 1 } else { b = m }
        }
        return a
    }

    static func first(after y: CGFloat, in offsets: [CGFloat], rows: Range<Int>, origin: CGFloat = 0) -> Int {
        var a = rows.lowerBound, b = rows.upperBound
        while a < b {
            let m = (a + b) / 2
            if origin + offsets[m] <= y { a = m + 1 } else { b = m }
        }
        return a
    }

    static func last(before y: CGFloat, in list: Element, offsets: [CGFloat]) -> Int {
        let row = max(0, first(atOrAfter: y, in: offsets) - 1)
        return list.isLazyGrid ? list.gridRowStart(row) : row
    }

    static func nearest(atOrAfter y: CGFloat, in offsets: [CGFloat]) -> Int? {
        offsets.isEmpty ? nil : min(first(atOrAfter: y, in: offsets), offsets.count - 1)
    }

    static func firstShown(in list: Element, from y: CGFloat, height: CGFloat, key: (Element) -> Value?) -> (key: Value, offset: CGFloat)? {
        let offsets = list.rowOffsets
        guard let rows = list.lazyRows, offsets.count == rows.count else { return nil }
        let heights = list.rowHeightList
        var row = max(0, first(atOrAfter: y, in: offsets) - 1)
        while row < rows.count && offsets[row] < y + height {
            if let shown = rows[row], row < heights.count, heights[row] > 0.5, offsets[row] + heights[row] > y + 0.5, let key = key(shown) {
                return (key, offsets[row])
            }
            row += 1
        }
        return nil
    }

    static func steadyOffsets(at y: CGFloat, height: CGFloat, origin: CGFloat, offsets: [CGFloat], realized: ClosedRange<Int>) -> Range<CGFloat>? {
        let bottom = y + height
        guard offsets.indices.contains(realized.upperBound),
              y > origin + offsets[realized.lowerBound], bottom < origin + offsets[realized.upperBound] else { return nil }
        let rows = realized.lowerBound..<realized.upperBound
        let top = first(after: y, in: offsets, rows: rows, origin: origin)
        let end = first(after: bottom, in: offsets, rows: rows, origin: origin)
        let lower = max(origin + offsets[top - 1], origin + offsets[end - 1] - height)
        let upper = min(origin + offsets[top], origin + offsets[end] - height)
        return lower < upper ? lower..<upper : nil
    }
}

struct LoomRowWindow {
    private let top: CGFloat
    private let viewport: CGFloat
    private(set) var lower: CGFloat
    private(set) var upper: CGFloat

    init(top: CGFloat, viewport: CGFloat, padding: CGFloat) {
        self.init(top: top, visibleTop: top, viewport: viewport, padding: padding)
    }

    init(top: CGFloat, visibleTop: CGFloat, viewport: CGFloat, padding: CGFloat) {
        self.top = top
        self.viewport = viewport
        lower = min(top, visibleTop) - viewport * padding
        upper = max(top, visibleTop) + viewport * (1 + padding)
    }

    mutating func cover(from first: CGFloat, to last: CGFloat, origin: CGFloat, margin: CGFloat = 0) {
        lower = min(lower, first - origin - viewport * margin)
        upper = max(upper, last - origin + viewport * (1 + margin))
    }

    mutating func clamp(lower minLower: CGFloat, upper maxUpper: CGFloat) {
        lower = max(lower, minLower)
        upper = min(upper, maxUpper)
    }

    func kept(viewports: CGFloat, slack: CGFloat) -> (lower: CGFloat, upper: CGFloat) {
        (min(lower, top - viewport * max(0.25, viewports + slack)), max(upper, top + viewport * max(1.25, 1 + viewports + slack)))
    }

    func findMissing(_ row: inout Int, in list: Element, offsets: [CGFloat]) -> Bool {
        guard row < offsets.count, offsets[row] <= upper else { return false }
        row = list.firstUnrealizedLazyRow(from: row, offsets: offsets, limit: upper, forward: true)
        return row < offsets.count && offsets[row] <= upper
    }

    func missing(in list: Element, offsets: [CGFloat], limit: Int) -> [Int]? {
        var missing: [Int] = []
        var row = LoomRowSearch.last(before: lower, in: list, offsets: offsets)
        while findMissing(&row, in: list, offsets: offsets) {
            missing.append(row)
            guard missing.count <= limit else { return nil }
            row += 1
        }
        return missing
    }

    func misses(below: Int, above: Int, in list: Element, offsets: [CGFloat]) -> Bool {
        let next = list.firstUnrealizedLazyRow(from: below, offsets: offsets, limit: upper, forward: true)
        if next < offsets.count, offsets[next] <= upper { return true }
        let previous = list.firstUnrealizedLazyRow(from: above, offsets: offsets, limit: lower, forward: false)
        return previous >= 0 && offsets[previous] >= lower
    }
}

struct LoomRowSpread {
    private var below: Int
    private var above: Int
    private var triesBelow = true

    init(below: Int, above: Int) {
        self.below = below
        self.above = above
    }

    mutating func next(in list: Element, offsets: [CGFloat], within window: LoomRowWindow) -> (row: Int, isBelow: Bool)? {
        while true {
            let hasBelow = below < offsets.count && offsets[below] <= window.upper
            let hasAbove = above >= 0 && offsets[above] >= window.lower
            guard hasBelow || hasAbove else { return nil }
            defer { triesBelow.toggle() }
            if triesBelow, hasBelow {
                below += 1
                if !list.isLazyRowRealized(below - 1) { return (below - 1, true) }
            } else if !triesBelow, hasAbove {
                above -= 1
                if !list.isLazyRowRealized(above + 1) { return (above + 1, false) }
            }
        }
    }
}

struct LoomStaleRows {
    private let rows: [Element?]
    private let kept: Range<Int>
    private let below: Range<Int>
    private let above: Range<Int>

    init?(in list: Element, offsets: [CGFloat], lower: CGFloat, upper: CGFloat) {
        guard let span = list.realizedSpan, span.upperBound < offsets.count else { return nil }
        if offsets[span.lowerBound] >= lower, offsets[span.upperBound] <= upper,
           (list.layoutParent?.style.spacing ?? 0) >= 0 { return nil }
        guard let rows = list.lazyRows, rows.count == offsets.count else { return nil }
        let first = LoomRowSearch.last(before: lower, in: list, offsets: offsets)
        let end = LoomRowSearch.first(after: upper, in: offsets, rows: first..<offsets.count)
        self.rows = rows
        kept = first..<end
        below = span.lowerBound..<max(span.lowerBound, min(first, span.upperBound + 1))
        above = max(end, span.lowerBound)..<max(end, span.lowerBound, span.upperBound + 1)
    }

    func indices(in list: Element, pinned: Int, retained: Int, selected: Int?, limit: Int) -> [Int] {
        var stale: [Int] = []
        if below.count + above.count > list.children.count * 4 {
            for row in list.children {
                guard let k = row.locals.last?.asInt, k >= 0, k < rows.count else { continue }
                if !kept.contains(k) && k != pinned && k != retained && k != selected {
                    stale.append(k)
                    if stale.count >= limit { break }
                }
            }
            return stale
        }
        for k in below where rows[k] != nil && k != pinned && k != retained && k != selected {
            stale.append(k)
            if stale.count >= limit { return stale }
        }
        for k in above.reversed() where rows[k] != nil && k != pinned && k != retained && k != selected {
            stale.append(k)
            if stale.count >= limit { return stale }
        }
        return stale
    }
}
