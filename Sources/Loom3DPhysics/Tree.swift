import LoomSIMD
import LoomWorkers

typealias P3Tree = BoxTree<P3AABB>

extension BoxTree where Box == P3AABB {
    @inline(__always) func next(_ i: inout Int32, crossing path: P3TreePath, before limit: Float) -> Int32? {
        next(&i) { path.crosses($0, before: limit) }
    }
}

struct P3TreePath {
    private let front: SIMD4<Float>
    private let back: SIMD4<Float>
    private let inverse: SIMD4<Float>
    private let parallel: SIMDMask<SIMD4<Int32>>
    private let level: Bool

    @inline(__always) private static func lanes(_ v: V3) -> SIMD4<Float> { SIMD4(v, v.z) }

    @inline(__always) init(from start: V3, to end: V3, extents: V3 = .zero) {
        front = Self.lanes(start + extents)
        back = Self.lanes(start - extents)
        let d = Self.lanes(end - start)
        let least = SIMD4<Float>(repeating: .leastNormalMagnitude)
        parallel = (d .< least) .& (d .> -least)
        level = any(parallel)
        inverse = 1 / d.replacing(with: 1, where: parallel)
    }

    @inline(__always) func crosses(_ box: P3AABB, before limit: Float) -> Bool {
        let lower = Self.lanes(box.lower), upper = Self.lanes(box.upper)
        if level && any(parallel .& ((front .< lower) .| (back .> upper))) { return false }
        let t1 = (lower - front) * inverse, t2 = (upper - back) * inverse
        let backward = t2 .< t1
        var enter = t1.replacing(with: t2, where: backward), exit = t2.replacing(with: t1, where: backward)
        if level {
            enter.replace(with: -.infinity, where: parallel)
            exit.replace(with: .infinity, where: parallel)
        }
        let last = simd_max(enter.evenHalf, enter.oddHalf), first = simd_min(exit.evenHalf, exit.oddHalf)
        return !(max(last.x, last.y, 0) > min(first.x, first.y, limit))
    }
}
