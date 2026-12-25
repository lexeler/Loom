import XCTest
import LoomSIMD
@testable import Loom3DPhysics

final class HullBuildTests: XCTestCase {
    private var random = P3Scenes.Random(0xB01D)

    private struct Reference {
        var verts: [V3], faces: [[Int32]], planes: [SIMD4<Float>], edges: [P3Edge]

        init(_ verts: [V3], _ faces: [[Int32]]) {
            self.verts = verts
            self.faces = faces
            planes = faces.map { f in
                let c = f.reduce(V3.zero) { $0 + verts[Int($1)] } / Float(f.count)
                var normal = V3.zero
                for i in f.indices { normal += cross3(verts[Int(f[i])] - c, verts[Int(f[(i + 1) % f.count])] - c) }
                normal = norm3(normal)
                return SIMD4(normal, dot3(normal, c))
            }
            edges = []
            for (fi, f) in faces.enumerated() {
                for i in f.indices {
                    let a = f[i], b = f[(i + 1) % f.count]
                    if let e = edges.firstIndex(where: { ($0.v1, $0.v2) == (a, b) || ($0.v1, $0.v2) == (b, a) }) {
                        edges[e].f2 = Int32(fi)
                    } else {
                        edges.append(P3Edge(v1: a, v2: b, f1: Int32(fi), f2: Int32(fi)))
                    }
                }
            }
        }

        init?(_ input: [V3]) {
            var pts: [V3] = []
            for p in input where !pts.contains(where: { lenSq3($0 - p) < 1e-8 }) { pts.append(p) }
            guard pts.count >= 4 else { return nil }
            let lo = pts.reduce(pts[0], vmin3), hi = pts.reduce(pts[0], vmax3), scale = max(len3(hi - lo), 1e-3), eps = 1e-4 * scale
            var lanes = P3HullLanes(), sides: [(normal: V3, offset: Float, on: [Int])] = []
            lanes.load(P3Rows(ContiguousArray(pts)), pts.count)
            for i in pts.indices {
                for j in pts.indices.dropFirst(i + 1) {
                    for k in pts.indices.dropFirst(j + 1) {
                        var normal = cross3(pts[j] - pts[i], pts[k] - pts[i])
                        let l = len3(normal)
                        if l < 1e-6 * scale * scale { continue }
                        normal /= l
                        var d = dot3(normal, pts[i])
                        let found = lanes.sides(of: normal, d, eps)
                        if found.above && found.below { continue }
                        if found.above { normal = -normal; d = -d }
                        if sides.contains(where: { dot3($0.normal, normal) > 1 - 1e-5 && abs($0.offset - d) < eps }) { continue }
                        sides.append((normal, d, pts.indices.filter { abs(dot3(normal, pts[$0]) - d) <= eps }))
                    }
                }
            }
            guard sides.count >= 4, sides.allSatisfy({ $0.on.count > 2 }) else { return nil }
            let loops = sides.map { side -> [Int] in
                let c = side.on.reduce(V3.zero) { $0 + pts[$1] } / Float(side.on.count), (t1, t2) = tangentBasis(side.normal)
                let angles = side.on.map { m in (atan2(dot3(pts[m] - c, t2), dot3(pts[m] - c, t1)), m) }
                var loop = angles.sorted { $0.0 < $1.0 }.map(\.1)
                while loop.count > 3, let i = loop.indices.first(where: { i in
                    let a = pts[loop[(i + loop.count - 1) % loop.count]], b = pts[loop[i]], c = pts[loop[(i + 1) % loop.count]]
                    return dot3(cross3(b - a, c - b), side.normal) < 1e-6 * scale * scale
                }) { loop.remove(at: i) }
                return loop
            }
            let kept = Set(loops.joined())
            var order: [Int] = []
            for side in sides { for m in side.on where kept.contains(m) && !order.contains(m) { order.append(m) } }
            self.init(order.map { pts[$0] }, loops.map { $0.map { Int32(order.firstIndex(of: $0)!) } })
        }
    }

    private func inertia(_ points: [V3], _ faces: [[Int32]], _ center: V3) -> [Double] {
        var sums = [Double](repeating: 0, count: 6)
        for face in faces {
            for i in 1..<(face.count - 1) {
                let corners = [face[0], face[i], face[i + 1]].map { points[Int($0)] - center }, sum = corners[0] + corners[1] + corners[2]
                let volume = Double(dot3(corners[0], cross3(corners[1], corners[2]))) / 6
                for (slot, (a, b)) in [(0, 0), (1, 1), (2, 2), (0, 1), (1, 2), (2, 0)].enumerated() {
                    let products = corners.reduce(Double(sum[a]) * Double(sum[b])) { $0 + Double($1[a]) * Double($1[b]) }
                    sums[slot] += volume / 20 * products
                }
            }
        }
        return [sums[1] + sums[2], sums[0] + sums[2], sums[0] + sums[1], -sums[3], -sums[4], -sums[5]]
    }

    private func vector(_ scale: Float = 1) -> V3 {
        V3(random.range(-scale, scale), random.range(-scale, scale), random.range(-scale, scale))
    }

    private func unit() -> V3 { norm3(vector() + V3(0, 0.001, 0)) }

    private func ring(_ count: Int, _ y: Float, _ radius: Float = 1) -> [V3] {
        (0..<count).map { i -> V3 in
            let angle = Float(i) / Float(count) * 2 * .pi
            return V3(cos(angle) * radius, y, sin(angle) * radius)
        }
    }

    private func grid(_ x: Int, _ y: Int, _ z: Int) -> [V3] {
        (0..<x * y * z).map { V3(Float($0 % x), Float($0 / x % y), Float($0 / x / y)) }
    }

    private func check(_ points: [V3], _ name: String, line: UInt = #line) {
        let expected = Reference(points), hull = P3HullBuilder.hull(points)
        guard let expected, let hull else { return XCTAssertEqual(expected == nil, hull == nil, name, line: line) }
        check(hull, expected, name, line: line)
    }

    private func check(_ hull: P3HullBuild, _ expected: Reference, _ name: String, line: UInt = #line) {
        XCTAssertEqual(hull.verts, expected.verts, name, line: line)
        XCTAssertEqual(hull.faces.map { Array(hull.faceVerts[Int($0.first)..<Int($0.first + $0.count)]) }, expected.faces, name, line: line)
        XCTAssertEqual(hull.planes, expected.planes, name, line: line)
        XCTAssertEqual(hull.edges.map { [$0.v1, $0.v2, $0.f1, $0.f2] }, expected.edges.map { [$0.v1, $0.v2, $0.f1, $0.f2] }, name, line: line)
    }

    private func wraps(_ points: [V3]) -> Bool {
        let pts = ContiguousArray(points), scale = len3(points.reduce(points[0], vmax3) - points.reduce(points[0], vmin3))
        var lanes = P3HullLanes()
        lanes.load(P3Rows(pts), pts.count)
        return P3HullWrap(pts, lanes, within: 5e-3 * scale, 1e-4 * scale) != nil
    }

    func testRoundAndRandomHullsMatchTryingEveryTriple() {
        for count in [4, 5, 9, 12, 13, 14, 16, 17, 21, 24, 32, 40] {
            let ball = (0..<count).map { _ in unit() }, cloud = (0..<count).map { _ in vector() }
            check(ball, "ball of \(count)")
            check(cloud, "cloud of \(count)")
            check(ball.map { $0 * V3(3, 0.2, 1) + V3(20, -7, 11) }, "flattened ball of \(count) far away")
            if count > 12 {
                XCTAssertTrue(wraps(ball))
                XCTAssertTrue(wraps(cloud))
            }
        }
    }

    func testFlatFacesWithManyCornersMatchTryingEveryTriple() {
        let turn = simd_quatf(angle: 0.7, axis: norm3(V3(1, 2, -1)))
        for (name, points) in [("cylinder", ring(16, -0.5) + ring(16, 0.5)), ("cone", ring(20, 0) + [V3(0, 2, 0)]), ("frustum", ring(9, 0) + ring(9, 1, 0.4)),
                               ("grid", grid(3, 3, 3)), ("plate", grid(6, 1, 6) + [V3(2, 1, 2)]), ("bar", grid(8, 2, 2))] {
            let turned = points.map { turn.act($0) }
            XCTAssertTrue(wraps(points), name)
            XCTAssertTrue(wraps(turned), name + " turned")
            check(points, name)
            check(points.reversed(), name + " in reverse")
            check(turned, name + " turned")
            check(points.map { turn.act($0) * 40 + V3(90, -30, 5) }, name + " large and moved")
        }
    }

    func testNearlyFlatAndNearlyStraightPointsMatchTryingEveryTriple() {
        for power in 2...7 {
            let noise = pow(10, -Float(power))
            check((0..<20).map { _ in vector() * V3(1, noise, 1) }, "sheet of thickness \(noise)")
            for points in [grid(3, 3, 3), ring(10, -1) + ring(10, 1), grid(9, 2, 2)] {
                check(points.map { $0 + vector(noise) }, "\(points.count) points moved by \(noise)")
            }
            let ends = (0..<5).map { _ in vector() }, between = (0..<16).map { i -> V3 in
                let a = ends[i % 5], b = ends[(i + 1 + i / 5 % 3) % 5], along = random.range(0, 1)
                return a + (b - a) * along + vector(noise)
            }
            check(ends + between, "points on lines moved by \(noise)")
            if power > 5 { XCTAssertTrue(wraps(ends + between)) }
            check((0..<9).flatMap { _ -> [V3] in let p = unit(); return [p, p + vector(noise)] }, "pairs \(noise) apart")
        }
    }

    func testTheTiltedPlaneOfAThinTriangleIsStillTried() {
        let points = [
            V3(-0.7693053, 1.440249, -0.5777996), V3(1.1930364, 1.0642532, -0.6663551), V3(-1.1535668, -0.41298538, -1.2242248),
            V3(0.8087748, -0.7889811, -1.3127803), V3(-0.8087748, 0.7889811, 1.3127803), V3(1.1535668, 0.41298538, 1.2242248),
            V3(-1.1930364, -1.0642532, 0.6663551), V3(0.7693053, -1.440249, 0.5777996), V3(-0.4178582, -0.76914185, -0.59059656),
            V3(-0.9741647, -0.45466593, -1.1380924), V3(-0.38465264, 0.7201245, -0.2888998), V3(0.32350993, -0.3155924, -0.5251121),
            V3(0.34607005, 0.12389564, 0.36726746),
        ]
        XCTAssertTrue(wraps(points))
        check(points, "two points almost on one line with a corner")
    }

    func testRefusedInputsStayRefused() {
        for points in [ring(20, 0), (0..<20).map { V3(Float($0), 0, 0) }, [V3](repeating: V3(1, 2, 3), count: 20), [.zero, V3(1, 0, 0), V3(0, 1, 0)]] {
            XCTAssertNil(P3HullBuilder.hull(points))
        }
        let thin = [V3(0.8138575, 0.43661752, 0.46636945), V3(0.9028322, 0.37104517, 0.09464868), V3(0.5166333, -0.077797316, -0.33074248), V3(0.2620123, -0.17126632, 0.28931075),
                    V3(0.82400215, 0.27944052, 0.007819909), V3(0.872901, 0.3362599, 0.06168251), V3(0.6444799, 0.07079546, -0.1899223), V3(0.40384024, -0.11919972, -0.056052737)]
        XCTAssertNil(P3HullBuilder.hull(thin))
        XCTAssertNil(Reference(thin))
    }

    func testBoxesShareOneTopology() {
        for half in [V3(repeating: 0.5), V3(2, 0.1, 7), vector().rounded(.up) + V3(repeating: 2)] {
            let verts = [V3(-1, -1, -1), V3(1, -1, -1), V3(1, 1, -1), V3(-1, 1, -1), V3(-1, -1, 1), V3(1, -1, 1), V3(1, 1, 1), V3(-1, 1, 1)].map { $0 * half }
            check(P3HullBuilder.box(half), Reference(verts, [[1, 2, 6, 5], [0, 4, 7, 3], [3, 7, 6, 2], [0, 1, 5, 4], [4, 5, 6, 7], [0, 3, 2, 1]]), "box \(half)")
        }
    }

    func testMassAndInertiaMatchTheSumOverTetrahedra() throws {
        let world = P3World(P3WorldDef())
        for points in [ring(12, -0.4) + ring(7, 0.6, 0.5), (0..<20).map { _ in unit() * V3(1, 0.3, 2) }, grid(3, 2, 4).map { $0 * V3(0.5, 1, 0.3) + V3(2, 0, -1) }] {
            let hull = try XCTUnwrap(P3HullBuilder.hull(points)), expected = try XCTUnwrap(Reference(points)), mass = P3HullBuilder.mass(hull, density: 2)
            let tensor = inertia(expected.verts, expected.faces, mass.center).map { Float($0 * 2) }, size = tensor[0] + tensor[1] + tensor[2]
            for (value, (a, b)) in zip(tensor, [(0, 0), (1, 1), (2, 2), (0, 1), (1, 2), (2, 0)]) {
                XCTAssertEqual(mass.inertia[a][b], value, accuracy: 1e-4 * size)
                XCTAssertEqual(mass.inertia[b][a], value, accuracy: 1e-4 * size)
            }
            let shape = world.addShape(world.createBody(P3BodyDef(type: .dynamic)), .hull(points: points)), found = world.shapeMass(shape), density = world.shapes[shape].density
            XCTAssertEqual(found.mass * 2, mass.mass * density, accuracy: 1e-4 * mass.mass * density)
            XCTAssertEqual(len3(found.center - mass.center), 0, accuracy: 1e-4)
            XCTAssertEqual(found.inertia[1][1] * 2, mass.inertia[1][1] * density, accuracy: 1e-4 * size * density)
        }
    }
}

extension P3HullBuilder {
    static func mass(_ h: P3HullBuild, density: Float) -> P3MassData {
        mass(verts: ContiguousArray(h.verts), h.verts.indices, faces: ContiguousArray(h.faces), h.faces.indices, faceVerts: ContiguousArray(h.faceVerts), density: density)
    }
}
