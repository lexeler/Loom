@testable import Loom3D
@testable import LoomCore
import LoomSIMD
import XCTest

final class SceneGeometry3DTests: XCTestCase {
    private struct Random {
        var state: UInt64

        mutating func bits() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }

        mutating func next() -> Float { Float(bits() >> 40) / Float(1 << 24) }
        mutating func signed(_ reach: Float) -> Float { (next() * 2 - 1) * reach }
        mutating func point(_ reach: Float) -> F3 { F3(signed(reach), signed(reach), signed(reach)) }
    }

    private struct Edge {
        let across: Double, down: Double, offset: Double

        init(_ a: SIMD2<Double>, _ b: SIMD2<Double>) {
            (across, down, offset) = (a.y - b.y, b.x - a.x, b.y * a.x - b.x * a.y)
        }

        func clip(_ line: Double, _ left: inout Double, _ right: inout Double) {
            if across == 0 {
                let at = offset + down * line
                if down > 0 ? at < 0 : at <= 0 { right = 0 }
            } else {
                let at = -offset / across + -down / across * line - 0.5
                if across > 0 { left = max(left, at) } else { right = min(right, at) }
            }
        }

        func matches(_ edge: RasterEdge3D) -> Bool {
            guard across != 0 else { return edge.side == (down > 0 ? .closed : .open) && edge.start == offset && edge.slope == down }
            return edge.side == (across > 0 ? .left : .right) && edge.start == -offset / across && edge.slope == -down / across
        }
    }

    private struct PlainShadow {
        static let side = 1024
        var depth = [Float](repeating: 1, count: side * side)
        var remaining = side * side * 16
        let matrix: M4

        func project(_ point: F3) -> F4 {
            let half = Float(Self.side) * 0.5, m = matrix.columns
            func column(_ v: F4) -> F4 { F4(v.x * half, v.y * -half, v.z, 0) }
            return column(m.0) * point.x + column(m.1) * point.y + column(m.2) * point.z + (column(m.3) + F4(half, half, 0, 0))
        }

        mutating func cast(_ a: F3, _ b: F3, _ c: F3, culls: Bool) {
            guard remaining >= 0 else { return }
            let first = project(a), second = project(b), third = project(c)
            let p = SIMD2(Double(first.x), Double(first.y))
            var q = SIMD2(Double(second.x), Double(second.y)), r = SIMD2(Double(third.x), Double(third.y))
            var area = (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
            guard area.isFinite, area != 0, area < 0 || !culls else { return }
            let top = max(0, (min(p.y, q.y, r.y) - 0.5).rounded(.up)), bottom = min(Double(Self.side - 1), (max(p.y, q.y, r.y) - 0.5).rounded(.down))
            guard top <= bottom, min(p.x, q.x, r.x) < Double(Self.side), max(p.x, q.x, r.x) >= 0 else { return }
            var dz1 = Double(second.z) - Double(first.z), dz2 = Double(third.z) - Double(first.z)
            if area < 0 {
                swap(&q, &r)
                swap(&dz1, &dz2)
                area = -area
            }
            let across = (dz1 * (r.y - p.y) - dz2 * (q.y - p.y)) / area, down = (dz2 * (q.x - p.x) - dz1 * (r.x - p.x)) / area
            let lift = min(0.02, 2.5 * max(abs(across), abs(down)) + Double(Float.ulpOfOne) * 2)
            let edges = [Edge(p, q), Edge(q, r), Edge(r, p)]
            remaining -= Int(bottom - top) + 1
            for row in Int(top)...Int(bottom) {
                let line = Double(row) + 0.5
                var left = 0.0, right = Double(Self.side)
                for edge in edges { edge.clip(line, &left, &right) }
                guard left < right else { continue }
                let start = Int(left.rounded(.up)), end = Int(right.rounded(.up))
                remaining -= end - start
                guard remaining >= 0 else { return }
                let initial = Double(first.z) + down * (line - p.y) + across * (Double(start) + 0.5 - p.x)
                for x in start..<end {
                    let z = initial + Double(x - start) * across
                    if z >= 0, Float(z + lift) < depth[row * Self.side + x] { depth[row * Self.side + x] = Float(z + lift) }
                }
            }
        }
    }

    private static let projection = SceneShadows3D.Projection(matrix: M3D.ortho(halfWidth: 4, halfHeight: 4, near: -4, far: 4), texel: 8.0 / 1024, bias: 0.001)

    @discardableResult
    private func compare(_ points: [F3], _ indices: [UInt32], culls: Bool, casters: [F3] = [], line: UInt = #line) -> Bool {
        let map = RasterShadow3D(), single = RasterShadow3D()
        map.begin(Self.projection)
        single.begin(Self.projection)
        var plain = PlainShadow(matrix: Self.projection.matrix)
        let vertices = points.map { RasterVertex3D(clip: F4($0, 1), world: $0, normal: F3(0, 0, 1), color: F4(1, 1, 1, 1), half: SIMD2(8, 8)) }
        map.castPlain(indices[...], base: 0, vertices, casters, culls: culls)
        let places = casters.isEmpty ? points : casters
        for i in stride(from: 0, to: indices.count - 2, by: 3) {
            let (a, b, c) = (Int(indices[i]), Int(indices[i + 1]), Int(indices[i + 2]))
            guard a < places.count, b < places.count, c < places.count else { continue }
            plain.cast(places[a], places[b], places[c], culls: culls)
            single.cast(places[a], places[b], places[c], culls: culls)
        }
        XCTAssertEqual(map.remaining, plain.remaining, line: line)
        XCTAssertEqual(single.remaining, plain.remaining, line: line)
        XCTAssertTrue(map.depth == plain.depth, "a mesh", line: line)
        XCTAssertTrue(single.depth == plain.depth, "one triangle at a time", line: line)
        return map.remaining < 0
    }

    func testRoundsLikeTheLibrary() {
        var random = Random(state: 3)
        var values: [Float] = [0, -0.0, 0.5, -0.5, 1.5, -1.5, 2.5, 0.49999997, -0.49999997, 0x1p23, -0x1p23, 0x1p23 - 0.5, 0.5 - 0x1p23, 0x1p22 + 0.5,
                               .greatestFiniteMagnitude, .infinity, -.infinity, .leastNonzeroMagnitude]
        for _ in 0..<50_000 {
            values.append(Float(bitPattern: UInt32(truncatingIfNeeded: random.bits())))
            values.append(random.signed(5000))
            values.append((random.signed(9000)).rounded() + 0.5)
        }
        let wrong = values.filter { value in
            let wide = Double(abs(value))
            return !value.isNaN && RasterVertex3D.nearest(value) != value.rounded() || wide < 1e15 && Double(RasterEdge3D.whole(wide)) != wide.rounded(.up)
        }
        XCTAssertEqual(wrong, [])
        XCTAssertTrue(RasterVertex3D.nearest(.nan).isNaN)
    }

    func testShadowDepthsEqualThePlainLoop() {
        var random = Random(state: 11)
        for (count, reach, size) in [(400, Float(5), Float(0.02)), (300, 4, 0.3), (60, 6, 3), (12, 3, 40), (8, 1, 3e4)] {
            var points: [F3] = []
            for _ in 0..<count {
                let place = random.point(reach)
                for _ in 0..<3 { points.append(place + random.point(size)) }
            }
            let indices = points.indices.map { UInt32($0) }
            compare(points, indices, culls: false)
            compare(points, indices, culls: true)
        }
    }

    func testShadowDepthsOnPixelLinesAndOddInput() {
        var random = Random(state: 5)
        var points: [F3] = [F3(.nan, 0, 0), F3(.infinity, 0, 0), F3(0, 0, .nan), F3(0, 0, .infinity), F3(1e30, 1, 0), F3(-1e30, -1, 0), F3(1, 1e38, 0), F3(0, 0, 1e38)]
        for _ in 0..<60 {
            let row = (random.signed(512)).rounded(), column = (random.signed(512)).rounded(), half = random.next() < 0.5 ? Float(0.5) : 0
            points.append(F3((column + half) / 128, (row + half) / 128, random.signed(4.5)))
        }
        var indices: [UInt32] = [0, 0, 0, 8, 8, 9, 200, 8, 9]
        for _ in 0..<450 { indices.append(UInt32(random.bits() % UInt64(points.count))) }
        indices.append(9)
        compare(points, indices, culls: false)
        compare(points, indices, culls: true)
        compare(points, indices, culls: false, casters: points.map { $0 * 0.5 })
        compare(points, [], culls: false)
        compare([], [0, 1, 2], culls: false)
    }

    func testStopsWhenTheShadowMapIsSpent() {
        let points = [F3(-9, -9, 0), F3(9, -9, 1), F3(0, 12, -1), F3(-1, -1, 3), F3(1, -1, 3), F3(0, 1, 3)]
        XCTAssertTrue(compare(points, Array(repeating: [0, 1, 2], count: 40).flatMap { $0 } + [3, 4, 5], culls: false))
    }

    func testTrianglesEqualThePlainSetup() {
        var random = Random(state: 21), kept = 0
        for (width, height) in [(1, 1), (17, 5), (400, 300), (1920, 1080)] {
            for culls in [false, true] {
                var frame = RasterFrame3D()
                frame.begin(SceneView3D(), width: width, height: height)
                let half = SIMD2(Float(width), Float(height)) / 2
                for i in 0..<1500 {
                    let size = [Float(0.004), 0.05, 0.6, 4][i & 3], place = random.point(1.1)
                    for _ in 0..<3 {
                        var clip = F4(place + random.point(size), 1)
                        clip.z = random.next()
                        if i % 7 == 0 { clip.y = (clip.y * half.y).rounded() / half.y }
                        frame.vertices.append(RasterVertex3D(clip: clip * (i % 5 == 0 ? 3 : 1), world: random.point(1), normal: F3(0, 0, 1), color: F4(1, 1, 1, 1), half: half))
                    }
                }
                let count = frame.vertices.count
                var surface = RasterSurface3D(material: 1, roughness: 128, metalness: 0)
                surface.culls = culls
                frame.add((0..<UInt32(count)).map { $0 }[...], base: 0, surface)
                var bands = Array(repeating: [UInt32](), count: frame.bands.count)
                for (i, triangle) in frame.triangles.enumerated() {
                    check(triangle, frame)
                    for band in Int(triangle.minY) / 16...Int(triangle.maxY) / 16 { bands[band].append(UInt32(i)) }
                }
                XCTAssertEqual(frame.bands, bands)
                XCTAssertEqual(frame.triangles.filter { Int($0.c) < count && Int($0.a) < count && Int($0.b) < count }.count, expected(frame, count, culls), "\(width)x\(height)")
                kept += frame.triangles.count
            }
        }
        XCTAssertGreaterThan(kept, 5000)
    }

    private func place(_ i: Int, _ frame: RasterFrame3D) -> SIMD2<Double> {
        let screen = frame.vertices[i].screen
        return SIMD2(Double(screen.x), Double(screen.y))
    }

    private func box(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ r: SIMD2<Double>, _ frame: RasterFrame3D) -> SIMD4<Double>? {
        let box = SIMD4(max(0, (min(p.x, q.x, r.x) - 0.875).rounded(.up)), min(Double(frame.width - 1), (max(p.x, q.x, r.x) - 0.125).rounded(.down)),
                        max(0, (min(p.y, q.y, r.y) - 0.875).rounded(.up)), min(Double(frame.height - 1), (max(p.y, q.y, r.y) - 0.125).rounded(.down)))
        return box.x <= box.y && box.z <= box.w ? box : nil
    }

    private func area(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ r: SIMD2<Double>) -> Double {
        (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
    }

    private func expected(_ frame: RasterFrame3D, _ count: Int, _ culls: Bool) -> Int {
        stride(from: 0, to: count, by: 3).filter { i in
            let codes = (0..<3).map { frame.vertices[i + $0].code }
            guard codes.allSatisfy({ $0 & (RasterVertex3D.near | RasterVertex3D.wide | RasterVertex3D.invalid) == 0 }),
                  codes[0] & codes[1] & codes[2] & RasterVertex3D.outside == 0 else { return false }
            let p = place(i, frame), q = place(i + 1, frame), r = place(i + 2, frame), turn = area(p, q, r)
            return turn != 0 && (turn < 0 || !culls) && box(p, q, r, frame) != nil
        }.count
    }

    private func check(_ made: RasterTriangle3D, _ frame: RasterFrame3D) {
        let p = place(Int(made.a), frame), q = place(Int(made.b), frame), r = place(Int(made.c), frame), size = area(p, q, r)
        XCTAssertGreaterThan(size, 0)
        XCTAssertEqual(box(p, q, r, frame), SIMD4(Double(made.minX), Double(made.maxX), Double(made.minY), Double(made.maxY)))
        XCTAssertTrue(Edge(q, r).matches(made.edges.0) && Edge(r, p).matches(made.edges.1) && Edge(p, q).matches(made.edges.2))
        let edges = [Edge(q, r), Edge(r, p), Edge(p, q)]
        let across = SIMD3(edges[0].across, edges[1].across, edges[2].across) / size, down = SIMD3(edges[0].down, edges[1].down, edges[2].down) / size
        let offset = SIMD3(q.x * r.y - r.x * q.y, r.x * p.y - p.x * r.y, p.x * q.y - q.x * p.y) / size
        let start = across * Double(made.minX) + down * Double(made.minY) + offset
        let corners = [made.a, made.b, made.c].map { frame.vertices[Int($0)].screen }
        let z = SIMD3(Double(corners[0].z), Double(corners[1].z), Double(corners[2].z)), inverse = SIMD3(Double(corners[0].w), Double(corners[1].w), Double(corners[2].w))
        XCTAssertEqual(made.depth, SIMD3(Float((start * z).sum()), Float((across * z).sum()), Float((down * z).sum())))
        XCTAssertEqual(made.weight, F3((start + (across + down) * 0.5) * inverse))
        XCTAssertEqual(made.weightX, F3(across * inverse))
        XCTAssertEqual(made.weightY, F3(down * inverse))
    }

    func testVerticesWithTheSameNormalAndColorKeepTheirOwn() {
        var mesh = MeshData(), random = Random(state: 9)
        let normals = [F3(0, 0, 1), F3(0, 1, 0), simd_normalize(F3(1, 2, 3))], colors: [UInt32] = [0xFF00_00FF, 0x8000_FF00, 0]
        for _ in 0..<300 { mesh.vertices.append(Vertex3D(random.point(0.5), normals[Int(random.bits() % 3)], colors[Int(random.bits() % 3)])) }
        mesh.indices = (0..<300).map { UInt32($0) }
        let surface = RasterSurface3D(material: 1, roughness: 128, metalness: 0)
        let turned = M3D.trs(F3(0.1, 0.2, 0.5), F3(20, 30, 40), F3(1, 2, 0.5))
        var whole = RasterFrame3D(), single = RasterFrame3D()
        whole.begin(SceneView3D(), width: 90, height: 70)
        single.begin(SceneView3D(), width: 90, height: 70)
        whole.add(mesh, turned, color: 0xFF80_C0FF, surface, SceneView3D())
        for vertex in mesh.vertices {
            var one = MeshData()
            (one.vertices, one.indices) = ([vertex], [0, 0, 0])
            single.add(one, turned, color: 0xFF80_C0FF, surface, SceneView3D())
        }
        XCTAssertEqual(whole.vertices.prefix(300).map(\.normal), single.vertices.map(\.normal))
        XCTAssertEqual(whole.vertices.prefix(300).map(\.color), single.vertices.map(\.color))
        XCTAssertEqual(whole.vertices.prefix(300).map(\.screen), single.vertices.map(\.screen))
        XCTAssertGreaterThan(Set(single.vertices.map(\.normal)).count * Set(single.vertices.map(\.color)).count, 8)
    }

    func testVerticesThatAreNotNumbersAreInvalid() {
        let half = SIMD2<Float>(8, 8), good = F4(0, 0, 0.5, 1)
        func code(_ clip: F4, _ world: F3 = .zero, _ normal: F3 = .zero) -> UInt8 { RasterVertex3D(clip: clip, world: world, normal: normal, color: .zero, half: half).code }
        XCTAssertEqual(code(good), 0)
        XCTAssertEqual(code(F4(0, 0, 0, 0)), RasterVertex3D.invalid)
        for bad in [Float.nan, .infinity, -.infinity] {
            for i in 0..<4 {
                var clip = good
                clip[i] = bad
                XCTAssertEqual(code(clip), RasterVertex3D.invalid)
                guard i < 3 else { continue }
                var part = F3.zero
                part[i] = bad
                XCTAssertEqual(code(good, part), RasterVertex3D.invalid)
                XCTAssertEqual(code(good, .zero, part), RasterVertex3D.invalid)
            }
        }
        XCTAssertEqual(code(F4(-1.1, 0, 0.5, 1)), RasterVertex3D.left)
        XCTAssertEqual(code(F4(0, 0, 1.5, 1)), RasterVertex3D.far)
        XCTAssertEqual(code(F4(0, 0, -0.5, 1)), RasterVertex3D.near)
        XCTAssertEqual(code(F4(0, 1.1, 1.5, 1)), RasterVertex3D.above | RasterVertex3D.far)
        XCTAssertEqual(code(F4(9, 0, -0.1, 1)), RasterVertex3D.right | RasterVertex3D.wide | RasterVertex3D.near)
    }
}
