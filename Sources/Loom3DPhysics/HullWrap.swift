import LoomSIMD

struct P3HullWrap {
    private(set) var groups: ContiguousArray<UInt64> = []
    private let pts: ContiguousArray<V3>
    private let lanes: P3HullLanes
    private let depth: Float
    private let tolerance: Float
    private var taken: ContiguousArray<UInt64>
    private var rims: ContiguousArray<(from: Int, to: Int, normal: V3)> = []

    init?(_ pts: ContiguousArray<V3>, _ lanes: P3HullLanes, within depth: Float, _ tolerance: Float) {
        self.pts = pts
        self.lanes = lanes
        self.depth = depth
        self.tolerance = tolerance
        taken = ContiguousArray(repeating: 0, count: pts.count)
        var start = 0
        for i in pts.indices where (pts[i].x, pts[i].y, pts[i].z) < (pts[start].x, pts[start].y, pts[start].z) { start = i }
        let axis = V3(0, 1, 0), next = lanes.flattest(pts[start], axis, V3(-1, 0, 0), tolerance)
        guard next != start, close(start, next, norm3(cross3(pts[next] - pts[start], axis)), opening: true) else { return nil }
        while let rim = rims.popLast() {
            if taken[rim.to] & 1 << UInt64(rim.from) == 0, !close(rim.from, rim.to, rim.normal) { return nil }
        }
        if groups.contains(.max >> UInt64(p3MaxPolyVertices - pts.count)) { return nil }
    }

    private mutating func close(_ from: Int, _ to: Int, _ normal: V3, opening: Bool = false) -> Bool {
        let a = pts[from], b = pts[to], corner = lanes.flattest(a, norm3(b - a), normal, tolerance)
        let outward = norm3(cross3(a - b, pts[corner] - b)), offset = dot3(outward, a)
        guard let near = lanes.corners(below: outward, offset, within: depth, tolerance) else { return false }
        if !groups.contains(near.close) { groups.append(near.close) }
        let flat = near.level | 1 << UInt64(from) | 1 << UInt64(to) | 1 << UInt64(corner)
        let first = opening ? from : to
        var last = first, next = opening ? following(from, flat, outward) : from, steps = 0
        repeat {
            guard next >= 0, taken[last] & 1 << UInt64(next) == 0 else { return false }
            taken[last] |= 1 << UInt64(next)
            rims.append((last, next, outward))
            last = next
            next = following(last, flat, outward)
            steps += 1
        } while last != first
        return steps > 2
    }

    private func following(_ corner: Int, _ group: UInt64, _ normal: V3) -> Int {
        let hub = pts[corner]
        var best = -1, side = V3.zero, length: Float = 0, rest = group & ~(1 << UInt64(corner))
        while rest != 0 {
            let m = rest.trailingZeroBitCount, d = pts[m] - hub, turn = dot3(cross3(side, d), normal), l = lenSq3(d)
            rest &= rest - 1
            let slack = 1e-5 * (length * l).squareRoot()
            if best < 0 || turn < -slack || (turn <= slack && l > length) { (best, side, length) = (m, d, l) }
        }
        return best
    }
}
