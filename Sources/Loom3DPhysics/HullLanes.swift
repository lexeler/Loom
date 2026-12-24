import LoomSIMD

@inline(__always) func laneMin(_ a: FW, _ b: FW) -> FW { a.replacing(with: b, where: b .< a) }
@inline(__always) func laneMax(_ a: FW, _ b: FW) -> FW { a.replacing(with: b, where: b .> a) }

struct P3HullLanes {
    private var corners = ContiguousArray<P3V3W>(repeating: P3V3W(), count: p3MaxPolyVertices / p3Lanes)
    private var count = 0
    private var used = 0

    @inline(__always) private static func gather(_ verts: P3Rows<V3>, _ first: Int, _ last: Int) -> P3V3W {
        let (x, y, z, _) = transpose(FW(verts[first], 0), FW(verts[min(first + 1, last)], 0), FW(verts[min(first + 2, last)], 0), FW(verts[min(first + 3, last)], 0))
        return P3V3W(x: x, y: y, z: z)
    }

    mutating func load(_ verts: P3Rows<V3>, _ vertices: Int) {
        count = (vertices + p3Lanes - 1) / p3Lanes
        used = vertices
        for k in 0..<count { corners[k] = Self.gather(verts, k * p3Lanes, vertices - 1) }
    }

    mutating func load(_ verts: P3Rows<V3>, _ vertices: Int, _ xf: P3Transform, _ out: inout ContiguousArray<V3>) {
        count = (vertices + p3Lanes - 1) / p3Lanes
        used = vertices
        let q = P3QuatW(v: P3V3W(xf.q.imag), w: FW(repeating: xf.q.real)), p = P3V3W(xf.p)
        for k in 0..<count {
            let moved = p + q.rotate(Self.gather(verts, k * p3Lanes, vertices - 1)), first = k * p3Lanes
            corners[k] = moved
            for lane in 0..<min(p3Lanes, vertices - first) { out[first + lane] = moved[lane] }
        }
    }

    func bounds(_ xf: P3Transform, along direction: V3) -> (lower: V3, upper: V3, near: Float, far: Float) {
        let q = P3QuatW(v: P3V3W(xf.q.imag), w: FW(repeating: xf.q.real)), p = P3V3W(xf.p), direction = P3V3W(direction)
        var low = P3V3W(FW(repeating: .infinity)), high = -low, near = low.x, far = high.x
        for k in 0..<count {
            let moved = p + q.rotate(corners[k]), along = moved.dot(direction)
            low = P3V3W(x: laneMin(low.x, moved.x), y: laneMin(low.y, moved.y), z: laneMin(low.z, moved.z))
            high = P3V3W(x: laneMax(high.x, moved.x), y: laneMax(high.y, moved.y), z: laneMax(high.z, moved.z))
            near = laneMin(near, along)
            far = laneMax(far, along)
        }
        return (V3(low.x.lowest, low.y.lowest, low.z.lowest), V3(high.x.highest, high.y.highest, high.z.highest), near.lowest, far.highest)
    }

    func corner(_ n: V3, at height: Float) -> V3 {
        let n = P3V3W(n)
        for k in 0..<count {
            let x = n.dot(corners[k])
            for lane in 0..<p3Lanes where x[lane] == height { return corners[k][lane] }
        }
        return corners[0][0]
    }

    func sides(of normal: V3, _ offset: Float, _ tolerance: Float) -> (above: Bool, below: Bool) {
        let n = P3V3W(normal)
        var above = false, below = false
        for k in 0..<count where !above || !below {
            let s = n.dot(corners[k]) - offset
            above = above || any(s .> tolerance)
            below = below || any(s .< -tolerance)
        }
        return (above, below)
    }

    func flattest(_ a: V3, _ axis: V3, _ normal: V3, _ tolerance: Float) -> Int {
        flattest(P3V3W(a), P3V3W(cross3(axis, normal)), P3V3W(normal), tolerance)
    }

    @inline(never) private func flattest(_ hub: P3V3W, _ x: P3V3W, _ y: P3V3W, _ tolerance: Float) -> Int {
        let nearest = FW(repeating: 0.9 * tolerance), zero = FW()
        var best = FW(repeating: -2), place = 0
        for k in 0..<count {
            let d = corners[k] - hub, along = d.dot(x), below = d.dot(y)
            let size = laneMax(along, zero - along) + laneMax(zero - below, zero)
            let turn = (along / size).replacing(with: best, where: size .<= nearest)
            if !any(turn .> best) { continue }
            best = FW(repeating: turn.highest)
            for lane in 0..<p3Lanes where turn[lane] == best[0] { place = k * p3Lanes + lane }
        }
        return min(place, used - 1)
    }

    func thin(_ pts: ContiguousArray<V3>, _ height: Float, _ triples: inout ContiguousArray<Int>) {
        var arms = corners, spans = ContiguousArray<FW>(repeating: FW(), count: count)
        let slack = 4 * height * height
        for i in 0..<used {
            let hub = P3V3W(pts[i])
            for k in (i / p3Lanes)..<count {
                arms[k] = corners[k] - hub
                spans[k] = arms[k].dot(arms[k])
            }
            for k in (i - i % p3Lanes)...i { spans[k / p3Lanes][k % p3Lanes] = .infinity }
            for j in (i + 1)..<max(used - 1, i + 1) {
                spans[j / p3Lanes][j % p3Lanes] = .infinity
                let edge = P3V3W(pts[j]) - hub, length = lenSq3(pts[j] - pts[i])
                let part = FW(repeating: (1 - 2e-6) * length - slack), least = FW(repeating: -slack * length)
                var most = least
                for k in ((j + 1) / p3Lanes)..<count {
                    let along = edge.dot(arms[k])
                    most = laneMax(most, along * along - spans[k] * part)
                }
                if all(most .<= least) { continue }
                for k in (j + 1)..<used {
                    let along = dot3(pts[j] - pts[i], pts[k] - pts[i])
                    if along * along - spans[k / p3Lanes][k % p3Lanes] * part[0] > least[0] { triples.append(i << 12 | j << 6 | k) }
                }
            }
        }
    }

    func corners(below n: V3, _ offset: Float, within depth: Float, _ tolerance: Float) -> (close: UInt64, level: UInt64)? {
        let n = P3V3W(n), t = FW(repeating: tolerance), deep = FW(repeating: depth)
        var found: (close: UInt64, level: UInt64) = (0, 0)
        for k in 0..<count {
            let below = FW(repeating: offset) - n.dot(corners[k])
            if any(below .< -t) { return nil }
            let close = below .< deep
            if !any(close) { continue }
            for lane in 0..<p3Lanes where close[lane] && k * p3Lanes + lane < used {
                let bit: UInt64 = 1 << UInt64(k * p3Lanes + lane)
                found.close |= bit
                if abs(below[lane]) <= 0.05 * tolerance { found.level |= bit }
            }
        }
        return found
    }

    static func lowest(_ verts: P3Rows<V3>, _ vertices: Int, _ n: V3) -> Float {
        let n = P3V3W(n)
        var low = FW(repeating: .infinity)
        for k in stride(from: 0, to: vertices, by: p3Lanes) { low = laneMin(low, n.dot(gather(verts, k, vertices - 1))) }
        return low.lowest
    }

    static func lowest(_ verts: P3Rows<V3>, _ vertices: Int, _ xf: P3Transform, _ n: V3) -> Float {
        let q = P3QuatW(v: P3V3W(xf.q.imag), w: FW(repeating: xf.q.real)), p = P3V3W(xf.p), n = P3V3W(n)
        var low = FW(repeating: .infinity)
        for k in stride(from: 0, to: vertices, by: p3Lanes) { low = laneMin(low, n.dot(p + q.rotate(gather(verts, k, vertices - 1)))) }
        return low.lowest
    }

    @inline(__always) func lowest(_ n: V3) -> Float { lowest(P3V3W(n)) }

    @inline(__always) func interval(_ n: V3) -> (low: Float, high: Float) { interval(P3V3W(n)) }

    @inline(never) private func lowest(_ n: P3V3W) -> Float {
        var low = FW(repeating: .infinity)
        for k in 0..<count { low = laneMin(low, n.dot(corners[k])) }
        return low.lowest
    }

    @inline(never) private func interval(_ n: P3V3W) -> (low: Float, high: Float) {
        var low = FW(repeating: .infinity), high = FW(repeating: -.infinity)
        for k in 0..<count {
            let x = n.dot(corners[k])
            low = laneMin(low, x)
            high = laneMax(high, x)
        }
        return (low.lowest, high.highest)
    }
}

struct P3HullSweep {
    var points = ContiguousArray<P3V3W>(repeating: P3V3W(), count: p3MaxPolyVertices)
    var edges = ContiguousArray<P3SweepEdge>(repeating: P3SweepEdge(), count: 4 * p3MaxPolyVertices)
    var center = P3V3W()
    var pointCount = 0
    var edgeCount = 0

    mutating func load(_ hull: P3PolyData, _ rows: P3GeometryRows) {
        let verts = P3Rows(rows.verts, from: hull.vStart), edges = P3Rows(rows.edges, from: hull.eStart)
        pointCount = Int(hull.vCount)
        edgeCount = hull.isBox ? 3 : Int(hull.eCount)
        center = P3V3W(hull.centroid)
        for k in 0..<pointCount { points[k] = P3V3W(verts[k]) }
        for k in 0..<edgeCount {
            let i = hull.isBox ? P3HullBuilder.boxEdgeDirections[k] : k
            let d = verts[Int(edges[i].v2)] - verts[Int(edges[i].v1)]
            self.edges[k] = P3SweepEdge(along: P3V3W(d), slack: FW(repeating: 1e-5 * len3(d)), index: i)
        }
    }
}

struct P3SweepEdge {
    var along = P3V3W(), slack = FW()
    var index = 0
}

struct P3TriangleLanes {
    var corners = P3V3W(), sides = P3V3W(), lengths = FW()
    var p = P3V3W(), q = P3V3W(), r = P3V3W()

    init() {}
    @inline(__always) init(_ a: V3, _ b: V3, _ c: V3) {
        let (x, y, z, _) = transpose(FW(a, 0), FW(b, 0), FW(c, 0), FW(a, 0)), (tx, ty, tz, _) = transpose(FW(b, 0), FW(c, 0), FW(a, 0), FW(b, 0))
        corners = P3V3W(x: x, y: y, z: z)
        sides = P3V3W(x: tx, y: ty, z: tz) - corners
        lengths = sides.dot(sides).squareRoot()
        p = P3V3W(a)
        q = P3V3W(b)
        r = P3V3W(c)
    }
}

struct P3EdgeArcs {
    var start = P3V3W(), end = P3V3W(), cross = P3V3W()

    @inline(__always) func apart(_ other: P3EdgeArcs) -> FW {
        let c = other.start.dot(cross), d = other.end.dot(cross), a = start.dot(other.cross), b = end.dot(other.cross)
        return laneMax(laneMax(c * d, a * b), -(c * b))
    }
}

extension P3V3W {
    @inline(__always) init(_ v: FW) { self.init(x: v, y: v, z: v) }
    @inline(__always) init(_ v: V3) { self.init(x: FW(repeating: v.x), y: FW(repeating: v.y), z: FW(repeating: v.z)) }
}

extension FW {
    var lowest: Float { @inline(__always) get { Swift.min(Swift.min(x, y), Swift.min(z, w)) } }
    var highest: Float { @inline(__always) get { Swift.max(Swift.max(x, y), Swift.max(z, w)) } }
}
