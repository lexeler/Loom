import LoomSIMD
import XCTest
@testable import LoomGame

final class NavMeshSearchTests: XCTestCase {
    private typealias Point = SIMD3<Float>

    private struct Random {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 33
        }
        mutating func range(_ low: Float, _ high: Float) -> Float { low + (high - low) * Float(next() % 65536) / 65535 }
    }

    private func terrain(_ side: Int, _ random: inout Random) -> [[Point]] {
        let heights = (0..<(side + 1) * (side + 1)).map { _ in random.range(0, 1) }
        func corner(_ x: Int, _ z: Int) -> Point { Point(Float(x) * 1.5, heights[z * (side + 1) + x], Float(z) * 1.5) }
        var polygons: [[Point]] = []
        for z in 0..<side {
            for x in 0..<side {
                let triangles = [[corner(x, z), corner(x, z + 1), corner(x + 1, z + 1)], [corner(x, z), corner(x + 1, z + 1), corner(x + 1, z)]]
                polygons += triangles.filter { _ in random.next() % 6 != 0 }
            }
        }
        return polygons
    }

    func testNearestPointIsTheClosestOfAllPolygons() throws {
        var random = Random(state: 5)
        for side in [1, 4, 9] {
            let mesh = LoomNavMesh(polygons: terrain(side, &random))
            for _ in 0..<300 {
                let edge = Float(side) * 1.5
                let point = Point(random.range(-4, edge + 4), random.range(-3, 4), random.range(-4, edge + 4))
                let nearest = try XCTUnwrap(mesh.nearest(point))
                let distances = (0..<mesh.polygonCount).map { simd_distance(mesh.closestPoint(on: $0, to: point), point) }
                XCTAssertEqual(simd_distance(nearest.point, point), try XCTUnwrap(distances.min()), accuracy: 1e-5)
                XCTAssertEqual(nearest.point, mesh.closestPoint(on: nearest.polygon, to: point))
                XCTAssertNil(mesh.nearest(point, maxDistance: simd_distance(nearest.point, point) * 0.99))
            }
        }
    }

    func testAUsedMeshFindsThePathsOfANewOne() {
        var random = Random(state: 11)
        let polygons = terrain(12, &random)
        let used = LoomNavMesh(polygons: polygons)
        var path: [Point] = [], expected: [Point] = [], found = 0
        for _ in 0..<60 {
            let from = Point(random.range(0, 18), 0, random.range(0, 18)), to = Point(random.range(0, 18), 0, random.range(0, 18))
            let reached = used.findPath(from: from, to: to, into: &path)
            XCTAssertEqual(reached, LoomNavMesh(polygons: polygons).findPath(from: from, to: to, into: &expected))
            XCTAssertEqual(path, expected)
            if reached { found += 1 }
        }
        XCTAssertGreaterThan(found, 30)
    }

    func testLinksLeadBothWaysThroughTheSamePortal() throws {
        var random = Random(state: 23)
        let mesh = LoomNavMesh(polygons: terrain(10, &random))
        var portals: [[Point]: Int] = [:]
        for polygon in 0..<mesh.polygonCount {
            for link in mesh.neighbours(of: polygon) {
                let ends = [mesh.linkLeft[link], mesh.linkRight[link]]
                for end in ends {
                    XCTAssertTrue(mesh.contains(polygon, x: end.x, z: end.z))
                }
                portals[ends, default: 0] += 1
                portals[ends.reversed(), default: 0] -= 1
            }
        }
        XCTAssertEqual(portals.count, mesh.portalCount * 2)
        XCTAssertTrue(portals.values.allSatisfy { $0 == 0 })
    }

    func testHeapPopsByScoreThenHigherCostThenNode() {
        var random = Random(state: 31), heap = LoomPathHeap()
        var expected: [(node: Int32, score: Float, cost: Float)] = []
        for _ in 0..<400 {
            let score = Float(random.next() % 12), item = (Int32(random.next() % 50), score, min(score, Float(random.next() % 6)))
            expected.append(item)
            heap.push(node: item.0, score: item.1, cost: item.2)
        }
        expected.sort { ($0.score, -$0.cost, $0.node) < ($1.score, -$1.cost, $1.node) }
        for item in expected {
            let popped = heap.pop()
            XCTAssertEqual(popped.node, item.node)
            XCTAssertEqual(popped.cost, item.cost)
        }
        XCTAssertTrue(heap.isEmpty)
    }
}
