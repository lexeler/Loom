import Foundation
import LoomSIMD

final class RasterShadow3D {
    private static let side = SceneShadows3D.mapSize
    private static let maxOverdraw = 16
    private var x = F4.zero, y = F4.zero, z = F4.zero, origin = F4.zero
    private var offset: Float = 0
    private var bias: Float = 0
    private(set) var depth: [Float] = []
    private(set) var remaining = 0
    private var corners: [F4] = []

    var bytes: Int { depth.capacity * MemoryLayout<Float>.stride + corners.capacity * MemoryLayout<F4>.stride }

    func begin(_ projection: SceneShadows3D.Projection) {
        let half = Float(Self.side) * 0.5
        func column(_ v: F4) -> F4 { F4(v.x * half, v.y * -half, v.z, 0) }
        let m = projection.matrix.columns
        (x, y, z, origin) = (column(m.0), column(m.1), column(m.2), column(m.3) + F4(half, half, 0, 0))
        offset = projection.texel * 1.5
        bias = projection.bias
        remaining = Self.side * Self.side * Self.maxOverdraw
        if depth.isEmpty {
            depth = Array(repeating: 1, count: Self.side * Self.side)
        } else {
            for i in depth.indices { depth[i] = 1 }
        }
    }

    @inline(__always)
    private func project(_ point: F3) -> F4 {
        x * point.x + y * point.y + z * point.z + origin
    }

    static func cardAxes(_ direction: F3) -> (right: F3, up: F3) {
        let across = simd_cross(F3(0, 1, 0), direction)
        let right = simd_length(across) > 1e-3 ? simd_normalize(across) : F3(1, 0, 0)
        return (right, simd_cross(direction, right))
    }

    func cast(_ a: F3, _ b: F3, _ c: F3, culls: Bool, cutout: RasterGlyphTriangle3D? = nil, opacity: RasterOpacity3D? = nil) {
        guard remaining >= 0 else { return }
        let first = project(a), second = project(b), third = project(c)
        let p = SIMD2(Double(first.x), Double(first.y))
        var q = SIMD2(Double(second.x), Double(second.y)), r = SIMD2(Double(third.x), Double(third.y))
        var area = (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
        guard area.isFinite, area != 0, area < 0 || !culls else { return }
        let low = pointwiseMin(p, pointwiseMin(q, r)), high = pointwiseMax(p, pointwiseMax(q, r))
        let top = max(0, (low.y - 0.5).rounded(.up)), bottom = min(Double(Self.side - 1), (high.y - 0.5).rounded(.down))
        guard top <= bottom, low.x < Double(Self.side), high.x >= 0 else { return }
        var dz1 = Double(second.z) - Double(first.z), dz2 = Double(third.z) - Double(first.z)
        let flipped = area < 0
        if flipped {
            swap(&q, &r)
            swap(&dz1, &dz2)
            area = -area
        }
        let across = (dz1 * (r.y - p.y) - dz2 * (q.y - p.y)) / area
        let down = (dz2 * (q.x - p.x) - dz1 * (r.x - p.x)) / area
        let slopeBias = min(0.02, 2.5 * max(abs(across), abs(down)) + Double(Float.ulpOfOne) * 2)
        let edges = (RasterEdge3D(p, q), RasterEdge3D(q, r), RasterEdge3D(r, p))
        var dx = F3.zero, dy = F3.zero
        if cutout != nil || opacity != nil {
            dx = F3(SIMD3(q.y - r.y, r.y - p.y, p.y - q.y) / area)
            dy = F3(SIMD3(r.x - q.x, p.x - r.x, q.x - p.x) / area)
            if flipped { dx = F3(dx.x, dx.z, dx.y); dy = F3(dy.x, dy.z, dy.y) }
        }
        remaining -= Int(bottom - top) + 1
        for row in Int(top)...Int(bottom) {
            let line = Double(row) + 0.5
            var left = 0.0, right = Double(Self.side)
            Self.clip(edges.0, line, &left, &right)
            Self.clip(edges.1, line, &left, &right)
            Self.clip(edges.2, line, &left, &right)
            guard left < right else { continue }
            let start = Int(left.rounded(.up)), end = Int(right.rounded(.up))
            remaining -= end - start
            guard remaining >= 0 else { return }
            let initial = Double(first.z) + down * (line - p.y) + across * (Double(start) + 0.5 - p.x)
            if cutout != nil || opacity != nil {
                let origin = F3(1, 0, 0) + dy * Float(line - p.y)
                for first in stride(from: start, to: end, by: 4) {
                    var values = F4.zero, steps = F4.zero, open = SIMDMask<SIMD4<Int32>>(repeating: false)
                    for x in first..<min(first + 4, end) {
                        let z = initial + Double(x - start) * across, value = Float(z + slopeBias)
                        guard z >= 0, value < depth[row * Self.side + x] else { continue }
                        (values[x - first], steps[x - first], open[x - first]) = (value, Float(Double(x) + 0.5 - p.x), true)
                    }
                    guard any(open) else { continue }
                    if let cutout { open = cutout.covers(origin, dx, dy, steps: steps, seen: open) }
                    if let opacity { for i in 0..<4 where open[i] { open[i] = opacity.covers(origin + dx * steps[i]) } }
                    for i in 0..<4 where open[i] { depth[row * Self.side + first + i] = values[i] }
                }
            } else {
                Self.write(&depth, row * Self.side + start, end - start, initial, across, slopeBias)
            }
        }
    }

    func castPlain(_ indices: ArraySlice<UInt32>, base: Int, _ vertices: [RasterVertex3D], _ casters: [F3], culls: Bool) {
        guard remaining >= 0 else { return }
        corners.removeAll(keepingCapacity: true)
        if casters.isEmpty {
            for i in base..<vertices.count { corners.append(project(vertices[i].world)) }
        } else {
            for point in casters { corners.append(project(point)) }
        }
        var depth: [Float] = [], left = remaining, i = indices.startIndex
        let corners = corners
        swap(&depth, &self.depth)
        while i + 2 < indices.endIndex, left >= 0 {
            let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
            i += 3
            guard a < corners.count, b < corners.count, c < corners.count else { continue }
            Self.fill(&depth, &left, corners[a], corners[b], corners[c], culls: culls)
        }
        swap(&depth, &self.depth)
        remaining = left
    }

    @inline(__always)
    private static func fill(_ depth: inout [Float], _ remaining: inout Int, _ first: F4, _ second: F4, _ third: F4, culls: Bool) {
        let p = SIMD2(Double(first.x), Double(first.y)), s = SIMD2(Double(second.x), Double(second.y)), t = SIMD2(Double(third.x), Double(third.y))
        let turn = (s.x - p.x) * (t.y - p.y) - (s.y - p.y) * (t.x - p.x), flipped = turn < 0
        guard turn.isFinite, turn != 0, flipped || !culls else { return }
        let last = Double(side - 1), low = min(p.y, min(s.y, t.y)) - 0.5, high = max(p.y, max(s.y, t.y)) - 0.5
        guard low <= last, high >= 0, min(p.x, min(s.x, t.x)) < Double(side), max(p.x, max(s.x, t.x)) >= 0 else { return }
        let top = RasterEdge3D.whole(max(0, low)), bottom = Int(min(last, high))
        guard top <= bottom else { return }
        let q = flipped ? t : s, r = flipped ? s : t, area = abs(turn)
        let dz1 = Double(flipped ? third.z : second.z) - Double(first.z), dz2 = Double(flipped ? second.z : third.z) - Double(first.z)
        let slope = SIMD2(dz1 * (r.y - p.y) - dz2 * (q.y - p.y), dz2 * (q.x - p.x) - dz1 * (r.x - p.x)) / area
        let bias = min(0.02, 2.5 * max(abs(slope.x), abs(slope.y)) + Double(Float.ulpOfOne) * 2)
        let one = RasterEdge3D(p, q), two = RasterEdge3D(q, r), three = RasterEdge3D(r, p)
        remaining -= bottom - top + 1
        for row in top...bottom {
            let line = Double(row) + 0.5
            var left = 0.0, right = Double(side)
            clip(one, line, &left, &right)
            clip(two, line, &left, &right)
            clip(three, line, &left, &right)
            guard left < right else { continue }
            let start = RasterEdge3D.whole(left), end = RasterEdge3D.whole(right)
            guard start < end else { continue }
            remaining -= end - start
            guard remaining >= 0 else { return }
            write(&depth, row &* side &+ start, end - start, Double(first.z) + slope.y * (line - p.y) + slope.x * (Double(start) + 0.5 - p.x), slope.x, bias)
        }
    }

    @inline(__always)
    private static func clip(_ edge: RasterEdge3D, _ line: Double, _ left: inout Double, _ right: inout Double) {
        let at = edge.start + edge.slope * line
        switch edge.side {
        case .left: left = max(left, at - 0.5)
        case .right: right = min(right, at - 0.5)
        case .open: if at <= 0 { right = 0 }
        case .closed: if at < 0 { right = 0 }
        }
    }

    @inline(__always)
    private static func write(_ depth: inout [Float], _ base: Int, _ count: Int, _ first: Double, _ step: Double, _ bias: Double) {
        precondition(base >= 0 && count >= 0 && base <= depth.count - count)
        var i = 0
        if count >= 4, first >= 0, first + Double(count - 1) * step >= 0 {
            var places = SIMD4<Double>(0, 1, 2, 3)
            while i <= count - 4 {
                let at = base &+ i, near = SIMD4<Float>(first + places * step + bias)
                let before = SIMD4(depth[at], depth[at &+ 1], depth[at &+ 2], depth[at &+ 3])
                let after = before.replacing(with: near, where: near .< before)
                depth[at] = after.x
                depth[at &+ 1] = after.y
                depth[at &+ 2] = after.z
                depth[at &+ 3] = after.w
                places += 4
                i &+= 4
            }
        }
        while i < count {
            let z = first + Double(i) * step
            if z >= 0 {
                let value = Float(z + bias)
                if value < depth[base &+ i] { depth[base &+ i] = value }
            }
            i &+= 1
        }
    }

    func visibility(_ world: F3, _ normal: F3) -> Float {
        remaining >= 0 ? Self.visibility(depth, project(world + normal * offset), bias) : 1
    }

    @inline(__always)
    static func visibility(_ depth: [Float], _ p: F4, _ bias: Float) -> Float {
        let side = Float(Self.side)
        guard p.x > 0, p.x < side, p.y > 0, p.y < side, p.z < 1 else { return 1 }
        let left = p.x - 1.25, top = p.y - 1.25, reference = p.z - bias, share: Float
        if let nearer = nearer(depth, left, top, reference) {
            let every = nearer.0 .& nearer.1 .& nearer.2 .& nearer.3, some = nearer.0 .| nearer.1 .| nearer.2 .| nearer.3
            if every[0] && every[1] && every[2] && every[3] { return 1 }
            share = some[0] || some[1] || some[2] || some[3] ? blended(bits(nearer), p.x, p.y, Int32(left), Int32(top)) : 0
        } else {
            share = filtered(depth, p.x, p.y, reference)
        }
        let fade = min(1, min(min(p.x, side - p.x), min(p.y, side - p.y)) * (24 / side))
        return 1 + (share - 1) * fade
    }

    typealias Nearer = SIMDMask<SIMD4<Int32>>

    @inline(__always)
    static func nearer(_ depth: [Float], _ x: Float, _ y: Float, _ z: Float) -> (Nearer, Nearer, Nearer, Nearer)? {
        guard x >= 0, y >= 0 else { return nil }
        let column = Int(x), row = Int(y)
        guard column >= 0, row >= 0, column < side - 3, row < side - 3 else { return nil }
        let start = row * side + column
        guard start + 3 * side + 3 < depth.count else { return nil }
        let reference = SIMD4(repeating: z)
        @inline(__always)
        func line(_ index: Int) -> Nearer {
            let first = start + index * side
            return reference .< SIMD4(depth[first], depth[first + 1], depth[first + 2], depth[first + 3])
        }
        return (line(0), line(1), line(2), line(3))
    }

    @inline(__always)
    static func bits(_ nearer: (Nearer, Nearer, Nearer, Nearer)) -> Int32 {
        let zero = SIMD4<Int32>.zero
        let upper = zero.replacing(with: SIMD4(1, 2, 4, 8), where: nearer.0) | zero.replacing(with: SIMD4(16, 32, 64, 128), where: nearer.1)
        let lower = zero.replacing(with: SIMD4(256, 512, 1024, 2048), where: nearer.2) | zero.replacing(with: SIMD4(4096, 8192, 16384, 32768), where: nearer.3)
        return (upper | lower).wrappedSum()
    }

    @inline(__always)
    private static func blended(_ nearer: Int32, _ x: Float, _ y: Float, _ column: Int32, _ row: Int32) -> Float {
        @inline(__always)
        func tap(_ x: Float, _ y: Float) -> Float {
            let i = Int32(x), j = Int32(y)
            let bits = nearer &>> ((j &- row) &* 4 &+ i &- column)
            let a = Float(bits & 1), b = Float(bits >> 1 & 1), c = Float(bits >> 4 & 1), d = Float(bits >> 5 & 1)
            let upper = a + (b - a) * (x - Float(i)), lower = c + (d - c) * (x - Float(i))
            return upper + (lower - upper) * (y - Float(j))
        }
        let left = x - 1.25, right = x + 0.25, top = y - 1.25, bottom = y + 0.25
        return ((tap(left, top) + tap(right, top)) + (tap(left, bottom) + tap(right, bottom))) * 0.25
    }

    static func filtered(_ depth: [Float], _ x: Float, _ y: Float, _ z: Float) -> Float {
        let left = x - 1.25, right = x + 0.25, top = y - 1.25, bottom = y + 0.25
        let upper = compare(depth, left, top, z) + compare(depth, right, top, z)
        let lower = compare(depth, left, bottom, z) + compare(depth, right, bottom, z)
        return (upper + lower) * 0.25
    }

    @inline(__always)
    private static func compare(_ depth: [Float], _ x: Float, _ y: Float, _ z: Float) -> Float {
        let left = x.rounded(.down), top = y.rounded(.down)
        let i = Int(left), j = Int(top)
        let x0 = max(0, min(i, side - 1)), x1 = max(0, min(i + 1, side - 1))
        let y0 = max(0, min(j, side - 1)) * side, y1 = max(0, min(j + 1, side - 1)) * side
        let a: Float = z < depth[y0 + x0] ? 1 : 0, b: Float = z < depth[y0 + x1] ? 1 : 0
        let c: Float = z < depth[y1 + x0] ? 1 : 0, d: Float = z < depth[y1 + x1] ? 1 : 0
        let upper = a + (b - a) * (x - left), lower = c + (d - c) * (x - left)
        return upper + (lower - upper) * (y - top)
    }
}
