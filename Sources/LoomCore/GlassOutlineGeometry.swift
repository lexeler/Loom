import Foundation

public enum GlassOutlineGeometry {
    private typealias Point = SIMD2<Double>
    private struct Edge { let a: Point, b: Point; let lowY: Double, highY: Double; let turn: Int }
    private struct Crossing { var x: Double; var turn: Int }

    private static let boundsPieces = 256, outlinePieces = 24, samples = 4

    private static let quadWeights: [(Double, Double, Double)] = (1...outlinePieces).map {
        let t = Double($0) / Double(outlinePieces), u = 1 - t
        return (u * u, 2 * u * t, t * t)
    }

    private static let cubicWeights: [(Double, Double, Double, Double)] = (1...outlinePieces).map {
        let t = Double($0) / Double(outlinePieces), u = 1 - t
        return (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
    }

    public static func fit(_ content: VectorContent, _ node: VectorNode, into rect: CGRect,
                           frame: (content: VectorContent, node: VectorNode)? = nil) -> (steps: [MetalGlassPathSDF.Step], box: CGRect)? {
        guard let source = bounds(content, node), source.width > 0, source.height > 0, rect.width > 0, rect.height > 0 else { return nil }
        let k = min(Double(rect.width / source.width), Double(rect.height / source.height))
        let dx = Double(rect.minX) + (Double(rect.width) - Double(source.width) * k) / 2 - Double(source.minX) * k
        let dy = Double(rect.minY) + (Double(rect.height) - Double(source.height) * k) / 2 - Double(source.minY) * k
        guard let visible = frame.map({ bounds($0.content, $0.node) }) ?? source else { return nil }
        let target = frame ?? (content, node)
        var steps: [MetalGlassPathSDF.Step] = []
        steps.reserveCapacity(Int(target.node.verbCount))
        func map(_ p: (x: Double, y: Double)) -> [Double] { [p.x * k + dx, p.y * k + dy] }
        target.content.steps(target.node) { verb, p in
            switch verb {
            case .move: steps.append(.move(map(p[0])))
            case .line: steps.append(.line(map(p[0])))
            case .quad: steps.append(.quad(map(p[0]), map(p[1])))
            case .cubic: steps.append(.cubic(map(p[0]), map(p[1]), map(p[2])))
            case .close: steps.append(.close)
            }
        }
        return (steps, CGRect(x: Double(visible.minX) * k + dx, y: Double(visible.minY) * k + dy, width: Double(visible.width) * k, height: Double(visible.height) * k))
    }

    public static func bounds(_ content: VectorContent, _ node: VectorNode) -> CGRect? {
        var hasPoint = false, ringHasPoint = false
        var low = Point.zero, high = Point.zero, last = Point.zero, start = Point.zero
        let step = 1.0 / Double(boundsPieces)
        func include(_ p: Point) {
            if !hasPoint { low = p; high = p; hasPoint = true; return }
            low = Point(min(low.x, p.x), min(low.y, p.y))
            high = Point(max(high.x, p.x), max(high.y, p.y))
        }
        func inside(_ cMin: Point, _ cMax: Point) -> Bool {
            guard hasPoint, low.x.isFinite, high.x.isFinite, low.y.isFinite, high.y.isFinite,
                  cMin.x.isFinite, cMax.x.isFinite, cMin.y.isFinite, cMax.y.isFinite else { return false }
            let absX = max(abs(cMin.x), abs(cMax.x)), absY = max(abs(cMin.y), abs(cMax.y))
            guard absX <= 1e100, absY <= 1e100 else { return false }
            return cMin.x - absX * 1e-13 > low.x && cMax.x + absX * 1e-13 < high.x &&
                   cMin.y - absY * 1e-13 > low.y && cMax.y + absY * 1e-13 < high.y
        }
        content.steps(node) { verb, p in
            switch verb {
            case .move:
                start = Point(p[0].x, p[0].y); last = start; ringHasPoint = false
            case .line:
                if !ringHasPoint { include(last); ringHasPoint = true }
                last = Point(p[0].x, p[0].y); include(last)
            case .quad:
                if !ringHasPoint { include(last); ringHasPoint = true }
                let from = last, a = Point(p[0].x, p[0].y), b = Point(p[1].x, p[1].y)
                if !inside(Point(min(from.x, min(a.x, b.x)), min(from.y, min(a.y, b.y))),
                           Point(max(from.x, max(a.x, b.x)), max(from.y, max(a.y, b.y)))) {
                    for i in 1...boundsPieces {
                        let t = Double(i) * step, u = 1 - t
                        include(u * u * from + 2 * u * t * a + t * t * b)
                    }
                }
                last = b
            case .cubic:
                if !ringHasPoint { include(last); ringHasPoint = true }
                let from = last, a = Point(p[0].x, p[0].y), b = Point(p[1].x, p[1].y), c = Point(p[2].x, p[2].y)
                if !inside(Point(min(min(from.x, a.x), min(b.x, c.x)), min(min(from.y, a.y), min(b.y, c.y))),
                           Point(max(max(from.x, a.x), max(b.x, c.x)), max(max(from.y, a.y), max(b.y, c.y)))) {
                    for i in 1...boundsPieces {
                        let t = Double(i) * step, u = 1 - t
                        let first: Point = u * u * u * from + 3 * u * u * t * a
                        include(first + 3 * u * t * t * b + t * t * t * c)
                    }
                }
                last = c
            case .close:
                ringHasPoint = false; last = start
            }
        }
        return hasPoint ? CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y) : nil
    }

    public static func outline(steps: [MetalGlassPathSDF.Step], box: CGRect, rect: CGRect, origin: CGPoint, scale: Double) -> GlassProgramOutline {
        let shift = Point(Double(origin.x), Double(origin.y))
        func move(_ v: [Double]) -> [Double] { [v[0] - shift.x, v[1] - shift.y] }
        let moved: [MetalGlassPathSDF.Step] = steps.map {
            switch $0 {
            case let .move(a): .move(move(a))
            case let .line(a): .line(move(a))
            case let .quad(a, b): .quad(move(a), move(b))
            case let .cubic(a, b, c): .cubic(move(a), move(b), move(c))
            case .close: .close
            }
        }
        let edges = buildEdges(steps)
        return GlassProgramOutline(steps: moved, box: box.offsetBy(dx: -origin.x, dy: -origin.y).glassBox,
                                   rect: rect.offsetBy(dx: -origin.x, dy: -origin.y).glassBox) {
            rasterize(edges, rect: rect, scale: scale, width: $0, height: $1)
        }
    }

    public static func coverage(_ rings: [[(x: Double, y: Double)]], rect: CGRect, scale: Double, width: Int, height: Int) -> [UInt8]? {
        guard width > 0, height > 0, width <= 4096, height <= 4096 else { return nil }
        var edges: [Edge] = []
        edges.reserveCapacity(rings.reduce(0) { $0 + $1.count })
        for ring in rings where !ring.isEmpty {
            var a = Point(ring[0].x, ring[0].y), first = a
            for i in 1...ring.count {
                let b = i < ring.count ? Point(ring[i].x, ring[i].y) : first
                if a.y != b.y { edges.append(Edge(a: a, b: b, lowY: min(a.y, b.y), highY: max(a.y, b.y), turn: b.y > a.y ? 1 : -1)) }
                a = b
            }
        }
        return rasterize(edges, rect: rect, scale: scale, width: width, height: height)
    }

    private static func buildEdges(_ steps: [MetalGlassPathSDF.Step]) -> [Edge] {
        var edges: [Edge] = []
        edges.reserveCapacity(steps.count * 2)
        var last = Point.zero, start = Point.zero, ringFirst = Point.zero, ringLast = Point.zero
        var ringHasStart = false, ringHasSegment = false
        func add(_ a: Point, _ b: Point) {
            if a.y != b.y { edges.append(Edge(a: a, b: b, lowY: min(a.y, b.y), highY: max(a.y, b.y), turn: b.y > a.y ? 1 : -1)) }
        }
        func begin() { if !ringHasStart { ringFirst = last; ringLast = last; ringHasStart = true } }
        func finish() { if ringHasSegment { add(ringLast, ringFirst) }; ringHasStart = false; ringHasSegment = false }
        for step in steps {
            switch step {
            case let .move(a):
                finish(); start = Point(a[0], a[1]); last = start; ringFirst = start; ringLast = start; ringHasStart = true
            case let .line(a):
                begin(); let p = Point(a[0], a[1]); add(ringLast, p); ringLast = p; ringHasSegment = true; last = p
            case let .quad(a, b):
                begin(); let from = last, p0 = Point(a[0], a[1]), p1 = Point(b[0], b[1])
                for w in quadWeights { let pt: Point = w.0 * from + w.1 * p0 + w.2 * p1; add(ringLast, pt); ringLast = pt }
                ringHasSegment = true; last = p1
            case let .cubic(a, b, c):
                begin(); let from = last, p0 = Point(a[0], a[1]), p1 = Point(b[0], b[1]), p2 = Point(c[0], c[1])
                for w in cubicWeights { let f: Point = w.0 * from + w.1 * p0; let pt: Point = f + w.2 * p1 + w.3 * p2; add(ringLast, pt); ringLast = pt }
                ringHasSegment = true; last = p2
            case .close:
                finish(); last = start
            }
        }
        finish()
        return edges
    }

    private static func rasterize(_ source: [Edge], rect: CGRect, scale: Double, width: Int, height: Int) -> [UInt8]? {
        guard width > 0, height > 0, width <= 4096, height <= 4096 else { return nil }
        var out = [UInt8](repeating: 0, count: width * height)
        if source.isEmpty { return out }
        let rectMinX = Double(rect.minX), rectMaxY = Double(rect.maxY), widthDouble = Double(width)
        let bounded = scale > 0 && scale.isFinite && scale <= 1e50 &&
            rectMinX.isFinite && rectMaxY.isFinite && abs(rectMinX) <= 1e100 && abs(rectMaxY) <= 1e100 &&
            source.allSatisfy { abs($0.a.x) <= 1e100 && abs($0.b.x) <= 1e100 && abs($0.a.y) <= 1e100 && abs($0.b.y) <= 1e100 }
        var edges = source, active: [Edge] = [], cursor = edges.count
        if bounded {
            edges.sort { $0.highY > $1.highY }
            cursor = 0
            active.reserveCapacity(min(edges.count, 64))
        } else {
            active = edges
        }
        var row = [Double](repeating: 0, count: width), crossings: [Crossing] = []
        crossings.reserveCapacity(min(edges.count, 64))
        for j in 0..<height {
            var dirtyMin = width, dirtyMax = 0
            for s in 0..<samples {
                let y = rectMaxY - (Double(j) + (Double(s) + 0.5) / Double(samples)) / scale
                while cursor < edges.count && edges[cursor].highY > y { active.append(edges[cursor]); cursor += 1 }
                if active.isEmpty { continue }
                crossings.removeAll(keepingCapacity: true)
                var i = 0
                while i < active.count {
                    let e = active[i]
                    if bounded && e.lowY > y {
                        let last = active.count - 1
                        if i != last { active[i] = active[last] }
                        active.removeLast()
                        continue
                    }
                    if (e.a.y <= y) != (e.b.y <= y) {
                        crossings.append(Crossing(x: (e.a.x + (y - e.a.y) / (e.b.y - e.a.y) * (e.b.x - e.a.x) - rectMinX) * scale, turn: e.turn))
                    }
                    i += 1
                }
                let count = crossings.count
                if count < 2 { continue }
                if count == 2 {
                    if crossings[1].x < crossings[0].x { crossings.swapAt(0, 1) }
                } else {
                    crossings.sort { $0.x < $1.x }
                }
                var winding = 0
                for k in 0..<(count - 1) {
                    winding += crossings[k].turn
                    guard winding != 0 else { continue }
                    let from = max(0, crossings[k].x), to = min(widthDouble, crossings[k + 1].x)
                    guard to > from else { continue }
                    let first = Int(from), last = min(width, Int(to.rounded(.up)))
                    if first >= last { continue }
                    dirtyMin = min(dirtyMin, first); dirtyMax = max(dirtyMax, last)
                    if last == first + 1 {
                        row[first] += to - from
                    } else {
                        row[first] += Double(first + 1) - from
                        for x in (first + 1)..<(last - 1) { row[x] += 1 }
                        row[last - 1] += to - Double(last - 1)
                    }
                }
            }
            if dirtyMin < dirtyMax {
                let base = j * width
                for x in dirtyMin..<dirtyMax {
                    out[base + x] = UInt8(max(0, min(255, (row[x] * 255 / Double(samples)).rounded())))
                    row[x] = 0
                }
            }
            if bounded && active.isEmpty && cursor == edges.count { break }
        }
        return out
    }
}
