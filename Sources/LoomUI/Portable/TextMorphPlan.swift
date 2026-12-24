import Foundation
import LoomCore
import LoomGeometry

struct TextMorphCounts: Equatable {
    var moved = 0
    var removed = 0
    var inserted = 0
    var lines = 0
}

enum TextMorphFills {
    static func leaving(_ glyphs: [TextMorphGlyph], shift: CGPoint) -> [CGRect] {
        var lines: [Int: CGRect] = [:]
        for glyph in glyphs {
            let frame = glyph.frame.offsetBy(dx: shift.x, dy: shift.y)
            lines[glyph.line] = lines[glyph.line]?.union(frame) ?? frame
        }
        return lines.sorted { $0.key < $1.key }.map { $0.value.insetBy(dx: -2, dy: -4) }
    }

    static func clipped(_ rect: CGRect, to clips: [CGRect]) -> [CGRect] {
        clips.compactMap { clip in
            let hit = rect.intersection(clip)
            return !hit.isNull && hit.width > 0.1 && hit.height > 0.1 ? hit : nil
        }
    }
}

struct TextMorphRaster: Equatable {
    let width: Int
    let height: Int
    let scale: CGFloat
    let outset: CGSize

    func pixel(y: CGFloat) -> Int {
        let raw = (y * scale).rounded()
        guard raw.isFinite else { return raw > 0 ? height : 0 }
        return Int(max(0, min(CGFloat(height), raw)))
    }
    func pixel(x: CGFloat) -> Int {
        let raw = ((x + outset.width) * scale).rounded()
        guard raw.isFinite else { return raw > 0 ? width : 0 }
        return Int(max(0, min(CGFloat(width), raw)))
    }

    func contents(_ slice: TextMorphSlice) -> CGRect {
        CGRect(x: CGFloat(slice.left) / CGFloat(width), y: CGFloat(slice.top) / CGFloat(height),
               width: CGFloat(slice.right - slice.left) / CGFloat(width), height: CGFloat(slice.bottom - slice.top) / CGFloat(height))
    }

    func frame(_ slice: TextMorphSlice) -> CGRect {
        CGRect(x: -outset.width + CGFloat(slice.left) / scale, y: -outset.height + CGFloat(slice.top) / scale,
               width: CGFloat(slice.right - slice.left) / scale, height: CGFloat(slice.bottom - slice.top) / scale)
    }

    func band(top: Int, bottom: Int) -> TextMorphSlice {
        TextMorphSlice(left: 0, right: width, top: top, bottom: bottom, offset: .zero)
    }
}

struct TextMorphSlice: Equatable {
    let left: Int
    let right: Int
    let top: Int
    let bottom: Int
    let offset: CGPoint

    var moves: Bool { abs(offset.x) >= 0.01 || abs(offset.y) >= 0.01 }
}

struct TextMorphText<Line: LoomLineGeometry> {
    static var maxBands: Int { LoomTextMorph.maxBands }

    let lines: [Line]
    let origins: [CGPoint]
    let ranges: [NSRange]
    let string: NSString
    let at: CGPoint

    init(lines: [Line], origins: [CGPoint], string: NSString, at: CGPoint) {
        self.lines = lines
        self.origins = origins
        self.string = string
        self.at = at
        ranges = lines.map(\.characterRange)
    }

    func start(_ line: Int) -> CGPoint { CGPoint(x: at.x + origins[line].x, y: at.y + origins[line].y) }

    func top(of line: Int, after previous: Int, in raster: TextMorphRaster) -> Int {
        line == 0 ? 0 : max(previous, cut(after: line - 1, in: raster))
    }

    func bottom(of line: Int, below top: Int, in raster: TextMorphRaster) -> Int {
        line + 1 == lines.count ? raster.height : max(top, cut(after: line, in: raster))
    }

    private func cut(after line: Int, in raster: TextMorphRaster) -> Int {
        let bottom = start(line).y + raster.outset.height + lines[line].metrics.descent
        let top = start(line + 1).y + raster.outset.height - lines[line + 1].metrics.ascent
        return raster.pixel(y: (bottom + top) / 2)
    }

    func bands(_ range: Range<Int>, in raster: TextMorphRaster) -> [TextMorphSlice] {
        guard !range.isEmpty else { return [] }
        var edges = [top(of: range.lowerBound, after: 0, in: raster)]
        for line in range.dropLast() {
            let cut = cut(after: line, in: raster)
            if cut > edges[edges.count - 1], cut < raster.height { edges.append(cut) }
        }
        let end = bottom(of: range.upperBound - 1, below: edges[edges.count - 1], in: raster)
        if end > edges[edges.count - 1] { edges.append(end) }
        let group = max(1, (edges.count - 1 + Self.maxBands - 1) / Self.maxBands)
        return stride(from: 0, to: edges.count - 1, by: group).map {
            raster.band(top: edges[$0], bottom: edges[min(edges.count - 1, $0 + group)])
        }
    }

    fileprivate func inked(from start: Int, to end: Int) -> Range<Int> {
        var a = start, b = end
        while a < b, TextMorphDiff.isSpaceUnit(string, at: a) { a = min(b, after(a)) }
        while b > a, TextMorphDiff.isSpaceUnit(string, at: b - 1) { b = max(a, before(b)) }
        return a..<b
    }

    private func after(_ index: Int) -> Int { max(index + 1, NSMaxRange(string.rangeOfComposedCharacterSequence(at: index))) }
    private func before(_ index: Int) -> Int { min(index - 1, string.rangeOfComposedCharacterSequence(at: index - 1).location) }

    fileprivate func leftEdge(of index: Int, line: Int, in raster: TextMorphRaster) -> Int {
        var space = index
        while space > ranges[line].location, TextMorphDiff.isSpaceUnit(string, at: space - 1) { space = max(ranges[line].location, before(space)) }
        return edge(index, space, line: line, in: raster)
    }

    fileprivate func rightEdge(of index: Int, line: Int, in raster: TextMorphRaster) -> Int {
        let end = NSMaxRange(ranges[line])
        var space = index
        while space < end, TextMorphDiff.isSpaceUnit(string, at: space) { space = min(end, after(space)) }
        return edge(index, space, line: line, in: raster)
    }

    private func edge(_ index: Int, _ space: Int, line: Int, in raster: TextMorphRaster) -> Int {
        let x = lines[line].caret(at: index).primary
        return raster.pixel(x: start(line).x + (space == index ? x : (x + lines[line].caret(at: space).primary) * 0.5))
    }
}

struct TextMorphWindowPlan<Line: LoomLineGeometry> {
    let old: TextMorphText<Line>
    let new: TextMorphText<Line>
    let window: TextMorphDiff.Window
    let oldLines: Range<Int>
    let newLines: Range<Int>

    init(from old: TextMorphText<Line>, to new: TextMorphText<Line>, window: TextMorphDiff.Window?) {
        self.old = old
        self.new = new
        let a = old.ranges, b = new.ranges
        guard let window else {
            self.window = TextMorphDiff.Window(a: NSRange(location: 0, length: old.string.length), b: NSRange(location: 0, length: new.string.length))
            oldLines = a.indices
            newLines = b.indices
            return
        }
        self.window = window
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix], NSMaxRange(a[prefix]) <= window.a.location { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix {
            let lineA = a[a.count - 1 - suffix], lineB = b[b.count - 1 - suffix]
            guard lineA.location >= NSMaxRange(window.a), lineB.location == lineA.location + window.delta, lineB.length == lineA.length else { break }
            suffix += 1
        }
        oldLines = prefix..<(a.count - suffix)
        newLines = prefix..<(b.count - suffix)
    }

    var keepsLines: Bool { oldLines.lowerBound > 0 || oldLines.upperBound < old.lines.count }

    var redrawsWholeLines: Bool {
        newLines.contains { !new.lines[$0].runsLeftToRight } || oldLines.contains { !old.lines[$0].runsLeftToRight }
    }

    func redrawnRanges(wholeLines: Bool) -> (old: NSRange, new: NSRange) {
        guard wholeLines else { return (window.a, window.b) }
        func span(_ lines: Range<Int>, _ ranges: [NSRange]) -> NSRange {
            guard let first = lines.first, let last = lines.last else { return NSRange(location: window.a.location, length: 0) }
            return NSRange(location: ranges[first].location, length: max(0, NSMaxRange(ranges[last]) - ranges[first].location))
        }
        return (span(oldLines, old.ranges), span(newLines, new.ranges))
    }

    func slices(in raster: TextMorphRaster, shift: CGPoint, wholeLines: Bool, limit: Int) -> (kept: [TextMorphSlice], uncovered: [CGRect])? {
        var slicer = TextMorphSlicer(plan: self, raster: raster, shift: shift, limit: limit)
        slicer.keepLines(old: 0, new: 0, count: oldLines.lowerBound)
        if wholeLines {
            slicer.uncover(newLines)
        } else {
            for line in newLines where !slicer.keepParts(ofLine: line) { return nil }
        }
        slicer.keepLines(old: oldLines.upperBound, new: newLines.upperBound, count: new.lines.count - newLines.upperBound)
        return (slicer.slices, slicer.uncovered)
    }

    func bands(oldRaster: TextMorphRaster?, newRaster: TextMorphRaster, shift: CGPoint) -> (kept: [TextMorphSlice], old: [TextMorphSlice], new: [TextMorphSlice]) {
        let changed = new.bands(newLines, in: newRaster)
        var slicer = TextMorphSlicer(plan: self, raster: newRaster, shift: shift, limit: .max)
        slicer.keepLines(old: 0, new: 0, count: oldLines.lowerBound)
        slicer.skip(to: changed.last?.bottom ?? 0)
        slicer.keepLines(old: oldLines.upperBound, new: newLines.upperBound, count: new.lines.count - newLines.upperBound)
        return (slicer.slices, oldRaster.map { old.bands(oldLines, in: $0) } ?? [], changed)
    }
}

private struct TextMorphSlicer<Line: LoomLineGeometry> {
    private let old: TextMorphText<Line>
    private let new: TextMorphText<Line>
    private let window: TextMorphDiff.Window
    private let raster: TextMorphRaster
    private let shift: CGPoint
    private let limit: Int
    private var cut = 0
    private var oldLine: Int
    private(set) var slices: [TextMorphSlice] = []
    private(set) var uncovered: [CGRect] = []

    init(plan: TextMorphWindowPlan<Line>, raster: TextMorphRaster, shift: CGPoint, limit: Int) {
        old = plan.old
        new = plan.new
        window = plan.window
        oldLine = plan.oldLines.lowerBound
        self.raster = raster
        self.shift = shift
        self.limit = limit
    }

    mutating func skip(to pixel: Int) { cut = max(cut, pixel) }

    private func offset(old a: Int, new b: Int, oldX: CGFloat = 0, newX: CGFloat = 0) -> CGPoint {
        let from = old.start(a), to = new.start(b)
        return CGPoint(x: to.x + newX - (from.x + oldX + shift.x), y: to.y - (from.y + shift.y))
    }

    private mutating func span(_ lines: ClosedRange<Int>) -> (top: Int, bottom: Int)? {
        let top = new.top(of: lines.lowerBound, after: cut, in: raster)
        cut = new.bottom(of: lines.upperBound, below: top, in: raster)
        return cut > top ? (top, cut) : nil
    }

    mutating func keepLines(old firstOld: Int, new firstNew: Int, count: Int) {
        var k = 0
        while k < count {
            let first = offset(old: firstOld + k, new: firstNew + k)
            var end = k + 1
            while end < count {
                let next = offset(old: firstOld + end, new: firstNew + end)
                if abs(next.x - first.x) >= 0.01 || abs(next.y - first.y) >= 0.01 { break }
                end += 1
            }
            if let (top, bottom) = span(firstNew + k...firstNew + end - 1) {
                slices.append(TextMorphSlice(left: 0, right: raster.width, top: top, bottom: bottom, offset: first))
            }
            k = end
        }
    }

    mutating func uncover(_ lines: Range<Int>) {
        guard let first = lines.first, let last = lines.last, let (top, bottom) = span(first...last) else { return }
        uncovered.append(raster.frame(raster.band(top: top, bottom: bottom)))
    }

    mutating func keepParts(ofLine line: Int) -> Bool {
        guard let (top, bottom) = span(line...line) else { return true }
        let start = new.ranges[line].location, end = NSMaxRange(new.ranges[line])
        let head = window.a.location, tail = NSMaxRange(window.b)
        var left = 0, right = raster.width
        if start < head {
            guard let parts = keep(start..<min(end, head), ofLine: line, delta: 0, top: top, bottom: bottom) else { return false }
            left = parts.map(\.right).max() ?? left
        }
        if end > tail {
            guard let parts = keep(max(start, tail)..<end, ofLine: line, delta: window.delta, top: top, bottom: bottom) else { return false }
            right = parts.map(\.left).min() ?? right
        }
        if start < tail, end > head, right > left {
            uncovered.append(raster.frame(TextMorphSlice(left: left, right: right, top: top, bottom: bottom, offset: .zero)))
        }
        return true
    }

    private mutating func keep(_ part: Range<Int>, ofLine line: Int, delta: Int, top: Int, bottom: Int) -> [TextMorphSlice]? {
        let ink = new.inked(from: part.lowerBound, to: part.upperBound)
        guard !ink.isEmpty else { return [] }
        let first = slices.count
        let inkStart = ink.lowerBound - delta, inkEnd = ink.upperBound - delta
        while oldLine > 0, NSMaxRange(old.ranges[oldLine - 1]) > inkStart { oldLine -= 1 }
        while oldLine < old.lines.count, NSMaxRange(old.ranges[oldLine]) <= inkStart { oldLine += 1 }
        while oldLine < old.lines.count, old.ranges[oldLine].location < inkEnd {
            let range = old.ranges[oldLine]
            let piece = new.inked(from: max(inkStart, range.location) + delta, to: min(inkEnd, NSMaxRange(range)) + delta)
            if !piece.isEmpty {
                let opensLine = piece.lowerBound == ink.lowerBound && part.lowerBound == new.ranges[line].location
                let closesLine = piece.upperBound == ink.upperBound && part.upperBound == NSMaxRange(new.ranges[line])
                let left = opensLine ? 0 : new.leftEdge(of: piece.lowerBound, line: line, in: raster)
                let right = closesLine ? raster.width : new.rightEdge(of: piece.upperBound, line: line, in: raster)
                if right > left {
                    guard slices.count < limit else { return nil }
                    slices.append(TextMorphSlice(left: left, right: right, top: top, bottom: bottom, offset: offset(
                        old: oldLine, new: line,
                        oldX: old.lines[oldLine].caret(at: piece.lowerBound - delta).primary,
                        newX: new.lines[line].caret(at: piece.lowerBound).primary
                    )))
                }
            }
            guard NSMaxRange(range) <= inkEnd else { break }
            oldLine += 1
        }
        return Array(slices[first...])
    }
}
