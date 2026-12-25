import LoomWorkers

typealias P2Tree = BoxTree<P2AABB>

extension BoxTree where Box == P2AABB {
    func query(_ box: P2AABB, into out: inout P2Buffer<Int32>) {
        visit(box) { out.append($0) }
    }

    func rayCast(from p1: V2, to p2: V2, maxFraction: Float, _ visit: (Int32, Float) -> Float) {
        let v = leftPerp(normalize(p2 - p1))
        let absV = V2(Swift.abs(v.x), Swift.abs(v.y))
        var maxF = maxFraction, i = root
        var segEnd = p1 + maxF * (p2 - p1)
        var segBox = P2AABB(lower: vmin(p1, segEnd), upper: vmax(p1, segEnd))
        while let item = next(&i, where: { box in
            guard box.overlaps(segBox) else { return false }
            let c = (box.lower + box.upper) * 0.5
            let h = (box.upper - box.lower) * 0.5
            return !(Swift.abs(dot(v, p1 - c)) - dot(absV, h) > 0)
        }) {
            let f = visit(item, maxF)
            if f == 0 { return }
            if f > 0 && f < maxF {
                maxF = f
                segEnd = p1 + maxF * (p2 - p1)
                segBox = P2AABB(lower: vmin(p1, segEnd), upper: vmax(p1, segEnd))
            }
        }
    }
}
