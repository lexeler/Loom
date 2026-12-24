import XCTest
import LoomSIMD
@testable import Loom3DPhysics

final class HullLanesTests: XCTestCase {
    private var random = P3Scenes.Random(0x5EED)

    private func vector(_ scale: Float) -> V3 {
        V3(random.range(-scale, scale), random.range(-scale, scale), random.range(-scale, scale))
    }

    private func unit() -> V3 { norm3(vector(1) + V3(0, 0.001, 0)) }

    private func turn() -> simd_quatf { simd_quatf(angle: random.range(-3, 3), axis: unit()) }

    private func span(_ axis: V3, _ points: [V3]) -> (low: Float, high: Float) {
        let heights = points.map { dot3(axis, $0) }
        return (heights.min()!, heights.max()!)
    }

    private func gap(_ axis: V3, _ a: [V3], _ b: [V3]) -> Float {
        let a = span(axis, a), b = span(axis, b)
        return b.low - a.high
    }

    private func rocks(_ counts: [Int], at offset: V3 = .zero) throws -> [P3HullBuild] {
        try [P3HullBuilder.box(V3(0.4, 0.3, 0.5))] + counts.map { count in try XCTUnwrap(P3HullBuilder.hull((0..<count).map { _ in offset + unit() * 0.6 })) }
    }

    private func add(_ hulls: [P3HullBuild], to world: P3World) -> [P3PolyData] {
        hulls.enumerated().map { i, hull in
            let index = world.addPoly(hull, isBox: i == 0)
            return world.polys[index]
        }
    }

    private func edgeAxes(_ a: P3HullBuild, _ b: [V3], _ edges: [P3Edge]) -> [V3] {
        a.edges.flatMap { e in
            edges.flatMap { f -> [V3] in
                let da = a.verts[Int(e.v2)] - a.verts[Int(e.v1)], db = b[Int(f.v2)] - b[Int(f.v1)], axis = cross3(da, db)
                return len3(axis) < 1e-3 * len3(da) * len3(db) ? [] : [norm3(axis), -norm3(axis)]
            }
        }
    }

    func testLanesMeasureEveryVertex() {
        for count in 3...p3MaxPolyVertices {
            let points = (0..<count).map { _ in vector(2) }, rows = P3Rows(ContiguousArray(points)), xf = P3Transform(p: vector(3), q: turn())
            var fixed = P3HullLanes(), moved = P3HullLanes(), out = ContiguousArray<V3>(repeating: .zero, count: p3MaxPolyVertices)
            fixed.load(rows, count)
            moved.load(rows, count, xf, &out)
            let there = points.map { xf.apply($0) }
            for (a, b) in zip(there, out) { XCTAssertLessThan(len3(a - b), 1e-5) }
            for axis in points.map({ norm3($0) }) + points.map({ -norm3($0) }) {
                let here = span(axis, points), away = span(axis, there), measured = fixed.interval(axis)
                XCTAssertEqual(measured.low, here.low, accuracy: 1e-5)
                XCTAssertEqual(measured.high, here.high, accuracy: 1e-5)
                XCTAssertEqual(fixed.lowest(axis), here.low, accuracy: 1e-5)
                XCTAssertEqual(moved.lowest(axis), away.low, accuracy: 1e-5)
                XCTAssertEqual(P3HullLanes.lowest(rows, count, axis), here.low, accuracy: 1e-5)
                XCTAssertEqual(P3HullLanes.lowest(rows, count, xf, axis), away.low, accuracy: 1e-5)
                XCTAssertEqual(dot3(axis, fixed.corner(axis, at: measured.high)), here.high, accuracy: 1e-5)
                let middle = (here.low + here.high) / 2
                XCTAssertTrue(fixed.sides(of: axis, middle, 1e-3) == (true, true))
                XCTAssertTrue(fixed.sides(of: axis, here.high, 1e-3) == (false, true))
                XCTAssertTrue(fixed.sides(of: axis, here.low, 1e-3) == (true, false))
            }
            let axis = unit(), bounds = fixed.bounds(xf, along: axis), away = span(axis, there)
            XCTAssertEqual(bounds.near, away.low, accuracy: 1e-5)
            XCTAssertEqual(bounds.far, away.high, accuracy: 1e-5)
            XCTAssertLessThan(len3(bounds.lower - there.reduce(there[0], vmin3)), 1e-5)
            XCTAssertLessThan(len3(bounds.upper - there.reduce(there[0], vmax3)), 1e-5)
        }
    }

    private func crossings(_ a: P3HullBuild, _ b: P3HullBuild, _ xf: P3Transform) -> [V3] {
        let na = a.planes.map { V3($0.x, $0.y, $0.z) }, nb = b.planes.map { -rotate(xf.q, V3($0.x, $0.y, $0.z)) }
        return a.edges.flatMap { e in
            b.edges.compactMap { f -> V3? in
                let n = na[Int(e.f1)], o = na[Int(e.f2)], c = nb[Int(f.f1)], d = nb[Int(f.f2)], along = cross3(o, n), across = cross3(d, c)
                let start = dot3(c, along), end = dot3(d, along), left = dot3(n, across), right = dot3(o, across)
                guard start * end < 0, left * right < 0, start * right > 0 else { return nil }
                let axis = norm3(cross3(a.verts[Int(e.v2)] - a.verts[Int(e.v1)], rotate(xf.q, b.verts[Int(f.v2)] - b.verts[Int(f.v1)])))
                return dot3(axis, n + o) < 0 ? -axis : axis
            }
        }
    }

    func testHullPairsTouchAlongTheirWidestGap() throws {
        let hulls = try rocks(Array(4...20)), world = P3World(), polys = add(hulls, to: world)
        var scratch = P3Scratch(), kinds: [UInt32: Int] = [:]
        for _ in 0..<1500 {
            let i = Int(random.range(0, Float(hulls.count))) % hulls.count, j = Int(random.range(0, Float(hulls.count))) % hulls.count
            let a = hulls[i], b = hulls[j], xf = P3Transform(p: unit() * random.range(0.5, 1.2), q: turn()), there = b.verts.map { xf.apply($0) }
            let faces = a.planes.map { V3($0.x, $0.y, $0.z) } + b.planes.map { -rotate(xf.q, V3($0.x, $0.y, $0.z)) }
            let widest = (faces + crossings(a, b, xf)).map { gap($0, a.verts, there) }.max()!
            var cache = P3SatCache()
            let manifold = P3Collide.polys(polys[i], polys[j], world.geometryRows, xf, &scratch, &cache)
            if widest > p3SpeculativeDistance + 1e-4 { XCTAssertEqual(manifold.count, 0) }
            if widest > p3SpeculativeDistance - 1e-4 || manifold.count == 0 { continue }
            kinds[cache.feature >> 28, default: 0] += 1
            XCTAssertEqual(gap(manifold.normal, a.verts, there), widest, accuracy: 0.001 + 0.05 * abs(widest))
        }
        for kind: UInt32 in 1...3 { XCTAssertGreaterThan(kinds[kind, default: 0], 50, "kind \(kind)") }
    }

    func testTriangleEdgesFindTheWidestGapOfEveryPair() throws {
        let sides = [P3Edge(v1: 0, v2: 1, f1: 0, f2: 1), P3Edge(v1: 1, v2: 2, f1: 0, f2: 1), P3Edge(v1: 2, v2: 0, f1: 0, f2: 1)]
        let hulls = try rocks([4, 5, 9, 20]), world = P3World(), polys = add(hulls, to: world)
        var scratch = P3Scratch(), found = 0
        for (hull, data) in zip(hulls, polys) {
            scratch.load(data, world.geometryRows)
            for _ in 0..<400 {
                let at = unit() * random.range(0.3, 0.8), triangle = (0..<3).map { _ in at + vector(0.7) }
                let widest = edgeAxes(hull, triangle, sides).map { gap($0, hull.verts, triangle) }.max()!, faces = widest - random.range(0.01, 0.1)
                let center = (triangle[0] + triangle[1] + triangle[2]) / 3
                let result = P3Collide.triangleEdges(triangle[0], triangle[1], triangle[2], center, data, faces, P3TriangleLanes(triangle[0], triangle[1], triangle[2]), scratch.sweep)
                if widest > p3SpeculativeDistance {
                    XCTAssertGreaterThan(result.sep, p3SpeculativeDistance)
                } else {
                    found += 1
                    XCTAssertEqual(result.sep, widest, accuracy: 1e-4)
                }
                XCTAssertEqual(gap(result.axis, hull.verts, triangle), result.sep, accuracy: 1e-4)
                guard result.i >= 0 else { continue }
                XCTAssertLessThan(abs(dot3(result.axis, norm3(triangle[(result.j + 1) % 3] - triangle[result.j]))), 1e-3)
                XCTAssertLessThan(abs(dot3(result.axis, norm3(hull.verts[Int(hull.edges[result.i].v2)] - hull.verts[Int(hull.edges[result.i].v1)]))), 1e-3)
            }
        }
        XCTAssertGreaterThan(found, 200)
    }

    func testTheAxisOfTheLastStepOnlyEndsPairsThatStayApart() throws {
        let shift = V3(3, -2, 1), hulls = try rocks([4, 7, 10, 17], at: shift)
        let world = P3World(), ground = world.createBody(P3BodyDef(type: .static))
        let triangle = world.addTriangle(ground, V3(-0.7, 0, -0.4), V3(0.1, 0.2, 0.8), V3(0.8, -0.1, -0.3), P3ShapeDef())
        let polys = add(hulls, to: world), targets = polys + [world.polys[world.shapes[triangle].poly]]
        var scratch = P3Scratch(), apart: [UInt32: Int] = [:], met: [UInt32: Int] = [:]
        for step in 0..<6000 {
            let a = polys[step % polys.count], b = targets[Int(random.range(0, Float(targets.count))) % targets.count], q = turn()
            let xf = P3Transform(p: a.centroid - rotate(q, b.centroid) + unit() * random.range(0.5, 1.2), q: q)
            var cache = P3SatCache()
            guard P3Collide.polys(a, b, world.geometryRows, xf, &scratch, &cache).count == 0 else { continue }
            let kind = cache.feature >> 28, turned = xf.q * simd_quatf(angle: 0.1, axis: unit())
            let next = P3Transform(p: a.centroid - rotate(turned, b.centroid) + (xf.apply(b.centroid) - a.centroid) * random.range(0.6, 1.1), q: turned)
            var fresh = P3SatCache()
            let again = P3Collide.polys(a, b, world.geometryRows, next, &scratch, &cache), first = P3Collide.polys(a, b, world.geometryRows, next, &scratch, &fresh)
            XCTAssertEqual(again.count, first.count)
            XCTAssertEqual(again.normal, first.normal)
            for k in 0..<min(again.count, first.count) { XCTAssertEqual(again.point(k).p, first.point(k).p) }
            if first.count == 0 { apart[kind, default: 0] += 1 } else { met[kind, default: 0] += 1 }
        }
        for kind: UInt32 in 1...3 {
            XCTAssertGreaterThan(apart[kind, default: 0], 50, "kind \(kind)")
            XCTAssertGreaterThan(met[kind, default: 0], 20, "kind \(kind)")
        }
    }

    func testCapsulesTouchHullsAlongTheirWidestGap() throws {
        let hulls = try rocks([4, 7, 10, 17]), world = P3World(), polys = add(hulls, to: world), radius: Float = 0.1
        var scratch = P3Scratch(), deep = 0, near = 0
        for step in 0..<4000 {
            let k = step % hulls.count, xf = P3Transform(p: unit() * random.range(0, 1), q: turn()), there = hulls[k].verts.map { xf.apply($0) }, half = vector(0.4)
            let faces = hulls[k].planes.map { -rotate(xf.q, V3($0.x, $0.y, $0.z)) }
            let sides = hulls[k].edges.map { e -> V3 in
                let axis = norm3(cross3(half, there[Int(e.v2)] - there[Int(e.v1)]))
                return dot3(axis, there[Int(e.v1)]) < 0 ? -axis : axis
            }
            let widest = (faces + sides).map { gap($0, [half, -half], there) }.max()!
            let manifold = P3Collide.segmentPoly(half, -half, radius, world.geometryRows.view(polys[k]), xf, &scratch)
            if widest - radius > p3SpeculativeDistance + 1e-4 { XCTAssertEqual(manifold.count, 0) }
            guard manifold.count > 0 else { continue }
            let reach = gap(manifold.normal, [half, -half], there)
            for i in 0..<manifold.count { XCTAssertGreaterThan(manifold.point(i).separation, reach - radius - 1e-4) }
            if widest > 0 { near += 1; continue }
            deep += 1
            XCTAssertEqual(reach, widest, accuracy: 1e-3)
        }
        XCTAssertGreaterThan(near, 200)
        XCTAssertGreaterThan(deep, 200)
    }

    func testTerrainKeepsTheDeepestOfManyPoints() {
        for _ in 0..<50 {
            var terrain = P3TerrainManifold(), points = P3Scratch().terrainPoints, deepest = Float.infinity
            for key in 0..<40 {
                var one = P3LocalManifold()
                one.normal = V3(0, -1, 0)
                for i in 0..<3 {
                    let separation = random.range(-1, 0)
                    deepest = min(deepest, separation)
                    one.add(vector(5), separation, UInt32(i))
                }
                terrain.add(one, UInt32(key), round: false, &points)
            }
            XCTAssertEqual(terrain.deepest, deepest)
            XCTAssertTrue((0..<terrain.count).contains { points[$0].sep == deepest })
            XCTAssertLessThanOrEqual(terrain.count, 32)
        }
    }

    func testHullHoldsAllItsPoints() throws {
        for count in [4, 5, 9, 23, p3MaxPolyVertices] {
            let points = (0..<count).map { _ in unit() * V3(1, 0.5, 2) }, hull = try XCTUnwrap(P3HullBuilder.hull(points))
            XCTAssertEqual(hull.verts.count - hull.edges.count + hull.faces.count, 2)
            for plane in hull.planes { for p in points { XCTAssertLessThan(dot3(V3(plane.x, plane.y, plane.z), p) - plane.w, 1e-3) } }
        }
    }
}
