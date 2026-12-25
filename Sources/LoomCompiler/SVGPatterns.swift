import Foundation
import LoomGeometry
import LoomCore

private struct SVGTiles {
    let owner: XMLElement
    let size: CGSize
    let turn: CGAffineTransform
    let content: CGAffineTransform
    let viewport: CGSize
    let isClipped: Bool
    let places: [CGPoint]

    func transform(_ place: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: place.x, y: place.y).concatenating(turn)
    }

    static func grid(_ size: CGSize, _ corner: CGPoint, _ turn: CGAffineTransform, covering box: CGRect, limit: Int) -> (columns: Range<Int>, rows: Range<Int>)? {
        let region = box.applying(turn.inverted()), slack = CGFloat(1e-6)
        let left = ((region.minX - corner.x) / size.width + slack).rounded(.down), right = ((region.maxX - corner.x) / size.width - slack).rounded(.down)
        let top = ((region.minY - corner.y) / size.height + slack).rounded(.down), bottom = ((region.maxY - corner.y) / size.height - slack).rounded(.down)
        guard [left, right, top, bottom].allSatisfy({ abs($0) < 1e9 }) else { return nil }
        guard right >= left, bottom >= top else { return (0..<0, 0..<0) }
        guard (right - left + 1) * (bottom - top + 1) <= CGFloat(max(limit, 0)) else { return nil }
        return (Int(left)..<Int(right) + 1, Int(top)..<Int(bottom) + 1)
    }

    static func places(_ grid: (columns: Range<Int>, rows: Range<Int>), _ size: CGSize, _ corner: CGPoint, _ turn: CGAffineTransform, covering box: CGRect) -> [CGPoint] {
        var places: [CGPoint] = []
        for row in grid.rows {
            for column in grid.columns {
                let place = CGPoint(x: corner.x + CGFloat(column) * size.width, y: corner.y + CGFloat(row) * size.height)
                if CGRect(origin: place, size: size).applying(turn).intersects(box) { places.append(place) }
            }
        }
        return places
    }
}

extension SVGBuilder {
    func pattern(_ paint: SVGPaint) -> XMLElement? {
        guard expandsPaints, case let .url(id, _) = paint, let target = ids[id], target.name == "pattern" else { return nil }
        return target
    }

    @inline(never)
    mutating func drawPatterned(_ shape: VectorNode, with target: XMLElement, style: SVGStyle, marked: Bool, skipping joins: Set<Int>) throws {
        hasExpandedPaints = true
        if boxClipDepth > 0 { warn("patterns under an objectBoundingBox clip are ignored") }
        var rest = shape
        rest.fill = .none
        guard boxClipDepth == 0, let tiles = try tiles(of: target, on: shape) else {
            rest.fill = fallback(style)
            if marked || (style.strokeFirst && !rest.fill.isNone && !rest.stroke.isNone) {
                try appendLayers(rest, style: style, marked: marked, skipping: joins)
            } else if !rest.fill.isNone || !rest.stroke.isNone || boxClipDepth > 0 {
                try appendShape(rest)
            }
            return
        }
        if marked, style.strokeFirst || style.markerIndex < 2 { warn("paint-order of markers over a pattern is ignored") }
        try spend()
        let whole = c.nodes.count
        var group = VectorNode()
        group.group = true
        (group.transform, group.opacity, group.clip) = (shape.transform, shape.opacity, shape.clip)
        c.nodes.append(group)
        (rest.transform, rest.opacity, rest.clip) = (-1, 1, -1)
        if !style.strokeFirst { try fill(shape, with: tiles, style: style) }
        if marked { try appendLayers(rest, style: style, marked: marked, skipping: joins) } else if !rest.stroke.isNone { try appendShape(rest) }
        if style.strokeFirst { try fill(shape, with: tiles, style: style) }
        closeGroup(whole)
    }

    private func fallback(_ style: SVGStyle) -> VectorPaint {
        guard case let .url(_, fallback) = style.fill else { return .none }
        return fallback == .current ? style.color.map { .color($0) } ?? .current : fallback
    }

    private mutating func tiles(of target: XMLElement, on shape: VectorNode) throws -> SVGTiles? {
        let links = chain(target)
        func attribute(_ name: String) -> String? {
            for link in links { if let value = link.attrs[name] { return value } }
            return nil
        }
        let box = c.outlineBox(shape), isBoxed = attribute("patternUnits") != "userSpaceOnUse"
        func side(_ name: String, _ axis: Int, _ whole: CGFloat) -> CGFloat {
            guard let raw = attribute(name) else { return 0 }
            return isBoxed ? CGFloat(SVGBuilder.boxFraction(raw) ?? 0) * whole : CGFloat(length(raw, axis: axis) ?? 0)
        }
        let size = CGSize(width: side("width", 0, box.width), height: side("height", 1, box.height))
        let corner = CGPoint(x: side("x", 0, box.width) + (isBoxed ? box.minX : 0), y: side("y", 1, box.height) + (isBoxed ? box.minY : 0))
        guard size.width > 0, size.height > 0 else { return nil }
        guard let owner = links.first(where: { !$0.children.isEmpty }) else { return nil }
        guard !expanding.contains(ObjectIdentifier(owner)) else { warn("a pattern inside itself is ignored"); return nil }

        var content = CGAffineTransform.identity, inner = viewport
        let numbers = SVGBuilder.numbers(attribute("viewBox") ?? "")
        if numbers.count == 4 {
            guard numbers[2] > 0, numbers[3] > 0 else { return nil }
            let (align, slice) = SVGBuilder.aspect(attribute("preserveAspectRatio")), bounds = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
            content = SVGBuilder.fit(viewBox: bounds, into: size, align: align, slice: slice)
            inner = bounds.size
        } else if attribute("patternContentUnits") == "objectBoundingBox" {
            content = CGAffineTransform(scaleX: box.width, y: box.height)
            inner = CGSize(width: 1, height: 1)
        }
        let turn = patternTransform(links)
        guard let grid = SVGTiles.grid(size, corner, turn, covering: box, limit: budget / 2) else {
            warn("a pattern with too many tiles is ignored")
            return nil
        }
        try spendVisit(grid.columns.count * grid.rows.count)
        let tiles = SVGTiles(owner: owner, size: size, turn: turn, content: content, viewport: inner, isClipped: clipsOverflow(target), places: SVGTiles.places(grid, size, corner, turn, covering: box))
        guard tiles.places.allSatisfy({ tiles.transform($0).fitsVector }) else {
            warn("a pattern with an extreme transform is ignored")
            return nil
        }
        return tiles
    }

    private mutating func patternTransform(_ links: [XMLElement]) -> CGAffineTransform {
        for link in links {
            guard let t = link.attrs["patternTransform"].flatMap(SVGBuilder.validTransform), abs(t.a * t.d - t.b * t.c) > 1e-9 else { continue }
            return aroundOrigin(t, props(link))
        }
        return .identity
    }

    private mutating func fill(_ shape: VectorNode, with tiles: SVGTiles, style: SVGStyle) throws {
        guard !tiles.places.isEmpty else { return }
        guard useDepth < limits.maxUseDepth else { throw SVGError(message: "patterns nested deeper than \(limits.maxUseDepth)") }
        let outer = (viewport, fontSize, contextPaints, markerContext), id = ObjectIdentifier(tiles.owner)
        expanding.insert(id)
        useDepth += 1
        defer {
            (viewport, fontSize, contextPaints, markerContext) = outer
            expanding.remove(id)
            useDepth -= 1
        }
        (viewport, contextPaints, markerContext) = (tiles.viewport, nil, nil)

        try spend()
        try spend()
        var outline = VectorNode()
        (outline.verbStart, outline.verbCount, outline.pointStart, outline.evenOdd) = (shape.verbStart, shape.verbCount, shape.pointStart, shape.evenOdd)
        outline.end = Int32(c.clipNodes.count + 1)
        var clip = VectorClip()
        (clip.start, clip.end) = (Int32(c.clipNodes.count), outline.end)
        c.clipNodes.append(outline)
        let window = c.nodes.count
        var group = VectorNode()
        group.group = true
        (group.opacity, group.clip) = (style.fillOpacity, try addClip(clip))
        patternWindows.insert(group.clip)
        c.nodes.append(group)

        try spend()
        let first = c.nodes.count
        var tile = VectorNode()
        tile.group = true
        c.nodes.append(tile)
        let inherited = inheritedStyle(tiles.owner), before = losses
        for child in tiles.owner.children { try element(child, style: inherited, pending: tiles.content) }
        closeGroup(first)
        let drawn = c.nodes.count - first
        var corners = 0
        for node in c.nodes[first...] { c.steps(node) { _, points in corners += max(1, points.count) } }
        let isTooMuch = drawn * (tiles.places.count - 1) > budget / 2 || copiedPoints + corners * tiles.places.count > limits.maxPoints * 2
        if isTooMuch || drawn == 0 && losses > before {
            if isTooMuch { warn("a pattern with too many tiles is ignored") }
            c.nodes.removeSubrange(first...)
            var plain = shape
            (plain.fill, plain.stroke, plain.transform, plain.opacity, plain.clip) = (fallback(style), .none, -1, 1, -1)
            if !plain.fill.isNone { try appendShape(plain) }
        } else if drawn > 0 {
            copiedPoints += corners * tiles.places.count
            let bounds = CGRect(origin: .zero, size: tiles.size)
            if reachesOutside(bounds, from: first, .identity) {
                if !tiles.isClipped { warn("what a pattern draws outside its tile is left out") }
                c.nodes[first].clip = try rectangleClip(bounds)
            }
            for (index, place) in tiles.places.enumerated() {
                if index > 0 {
                    for original in first..<first + drawn {
                        try spend()
                        var copy = c.nodes[original]
                        copy.end += Int32(index * drawn)
                        c.nodes.append(copy)
                    }
                }
                c.nodes[first + index * drawn].transform = addTransform(tiles.transform(place))
            }
        }
        closeGroup(window)
    }
}

private extension CGAffineTransform {
    var fitsVector: Bool { [a, b, c, d, tx, ty].allSatisfy { abs(Float($0)) < 1e7 } }
}

extension VectorContent {
    func outlineBox(_ node: VectorNode, _ transform: CGAffineTransform = .identity) -> CGRect {
        var low = SIMD2<Double>(repeating: .infinity), high = SIMD2<Double>(repeating: -.infinity), start = SIMD2<Double>.zero, last = start
        func add(_ point: SIMD2<Double>) {
            low.replace(with: point, where: point .< low)
            high.replace(with: point, where: point .> high)
        }
        steps(node) { verb, points in
            let from = last, p = points.map { point in
                let moved = CGPoint(x: point.x, y: point.y).applying(transform)
                return SIMD2(Double(moved.x), Double(moved.y))
            }
            last = p.last ?? start
            if verb == .move { start = last }
            add(last)
            guard verb == .quad || verb == .cubic else { return }
            let corners = [from] + p
            for axis in 0...1 {
                let slopes: [Double] = zip(corners, corners.dropFirst()).map { $1[axis] - $0[axis] }
                for t in Self.roots(slopes) where t > 0 && t < 1 { add(Self.point(corners, at: t)) }
            }
        }
        guard low.x <= high.x, low.y <= high.y else { return .zero }
        return CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
    }

    static func point(_ corners: [SIMD2<Double>], at t: Double) -> SIMD2<Double> {
        var points = corners
        while points.count > 1 {
            points = zip(points, points.dropFirst()).map { (a: SIMD2<Double>, b: SIMD2<Double>) in a + (b - a) * t }
        }
        return points[0]
    }

    private static func roots(_ slopes: [Double]) -> [Double] {
        guard slopes.count == 3 else { return [slopes[0] / (slopes[0] - slopes[1])] }
        let bend: Double = slopes[2] - 2 * slopes[1] + slopes[0], half: Double = slopes[1] - slopes[0]
        let root: Double = max(0, half * half - bend * slopes[0]).squareRoot()
        return [(root - half) / bend, (-root - half) / bend, -slopes[0] / (2 * half)]
    }
}
