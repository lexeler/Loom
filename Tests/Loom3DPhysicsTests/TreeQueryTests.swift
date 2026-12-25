import XCTest
import LoomSIMD
@testable import Loom3DPhysics

final class TreeQueryTests: XCTestCase {
    private func vector(_ r: inout P3Scenes.Random, _ reach: Float) -> V3 {
        V3(r.range(-reach, reach), r.range(-reach, reach), r.range(-reach, reach))
    }

    private func box(_ r: inout P3Scenes.Random) -> P3AABB {
        let center = vector(&r, 12), half = V3(r.range(0.1, 2), r.range(0.1, 2), r.range(0.1, 2))
        return P3AABB(lower: center - half, upper: center + half)
    }

    private func changingTree(_ r: inout P3Scenes.Random, _ check: (P3Tree, [Int32: P3AABB], inout P3Scenes.Random) -> Void) {
        var tree = P3Tree()
        var leaves: [Int32: Int32] = [:], boxes: [Int32: P3AABB] = [:]
        check(tree, boxes, &r)
        for round in 0..<240 {
            let item = Int32(r.range(0, 60))
            if let leaf = leaves[item] {
                switch round % 3 {
                case 0:
                    tree.remove(leaf)
                    leaves[item] = nil
                    boxes[item] = nil
                case 1:
                    boxes[item] = box(&r)
                    tree.move(leaf, boxes[item]!)
                default:
                    boxes[item] = boxes[item]!.union(box(&r))
                    tree.enlarge(leaf, boxes[item]!)
                    if round % 2 == 0 { tree.rebuild() }
                }
            } else {
                boxes[item] = box(&r)
                leaves[item] = tree.insert(boxes[item]!, data: item)
            }
            check(tree, boxes, &r)
        }
        for (item, leaf) in leaves.sorted(by: { $0.key < $1.key }) {
            tree.remove(leaf)
            boxes[item] = nil
            check(tree, boxes, &r)
        }
        XCTAssertEqual(tree.root, -1)
    }

    func testBoxVisitsEveryOverlappingLeafOnceWhileTheTreeChanges() {
        var random = P3Scenes.Random(11)
        changingTree(&random) { tree, boxes, r in
            let area = box(&r).inflated(2)
            var visited: [Int32] = []
            tree.visit(area) { visited.append($0) }
            XCTAssertEqual(visited.sorted(), boxes.filter { $0.value.overlaps(area) }.map(\.key).sorted())
        }
    }

    func testPathVisitsTheLeavesItCrosses() {
        var random = P3Scenes.Random(12)
        var turn = 0
        changingTree(&random) { tree, boxes, r in
            turn += 1
            var path = vector(&r, 20)
            if turn % 4 != 0 { path[turn % 3] = 0 }
            if turn % 8 == 1 { path[(turn + 1) % 3] = 0 }
            let from = vector(&r, 12), extents = turn % 2 == 0 ? V3.zero : V3(0.5, 0.25, 0.75), limit = r.range(0.2, 1)
            var visited: [Int32] = []
            var i = tree.root
            let line = P3TreePath(from: from, to: from + path, extents: extents)
            while let item = tree.next(&i, crossing: line, before: limit) { visited.append(item) }
            XCTAssertEqual(Set(visited).count, visited.count)
            for (item, box) in boxes {
                var enter = 0.0, exit = Double(limit), gap = 0.0
                for axis in 0..<3 {
                    let low = Double(box.lower[axis] - extents[axis] - from[axis]), high = Double(box.upper[axis] + extents[axis] - from[axis])
                    guard path[axis] != 0 else {
                        gap = max(gap, low, -high)
                        continue
                    }
                    let a = low / Double(path[axis]), b = high / Double(path[axis])
                    enter = max(enter, min(a, b))
                    exit = min(exit, max(a, b))
                }
                if gap == 0 && enter + 1e-4 < exit { XCTAssertTrue(visited.contains(item), "\(item) on turn \(turn)") }
                if gap > 1e-4 || enter > exit + 1e-4 { XCTAssertFalse(visited.contains(item), "\(item) on turn \(turn)") }
            }
        }
        XCTAssertGreaterThan(turn, 240)
    }

    func testPathFollowsAShrinkingLimit() {
        var tree = P3Tree()
        for i in 0..<64 {
            let x = Float((i * 37) % 64)
            _ = tree.insert(P3AABB(lower: V3(x, -1, -1), upper: V3(x + 0.5, 1, 1)), data: Int32(x))
        }
        var nearest: Int32 = .max, visits = 0, i = tree.root
        let line = P3TreePath(from: V3(-1, 0, 0), to: V3(63, 0, 0))
        while let item = tree.next(&i, crossing: line, before: nearest == .max ? 1 : Float(nearest + 1) / 64) {
            visits += 1
            nearest = min(nearest, item)
        }
        XCTAssertEqual(nearest, 0)
        XCTAssertLessThan(visits, 64)
    }

    func testPathAlongAFaceSurvivesAVanishingSlope() {
        for axis in 0..<3 {
            var tree = P3Tree(), split = V3(repeating: 1)
            split[axis] = 0
            _ = tree.insert(P3AABB(lower: -split, upper: V3(repeating: 1)), data: 1)
            _ = tree.insert(P3AABB(lower: V3(repeating: -1), upper: split), data: 2)
            for slope in [0, Float.leastNonzeroMagnitude, .leastNormalMagnitude / 8, .leastNormalMagnitude] {
                for side: Float in [1, -1] {
                    for step in 1...2 {
                        var from = V3.zero, to = V3.zero, visited: [Int32] = []
                        from[(axis + step) % 3] = 2 * side
                        to[(axis + step) % 3] = -2 * side
                        to[axis] = slope * side
                        var i = tree.root
                        let line = P3TreePath(from: from, to: to)
                        while let item = tree.next(&i, crossing: line, before: 1) { visited.append(item) }
                        XCTAssertTrue(visited.contains(side > 0 ? 1 : 2), "slope \(to[axis]) on axis \(axis)")
                        if slope == 0 { XCTAssertEqual(visited.count, 2) }
                    }
                }
            }
        }
    }

    private func crowd(_ r: inout P3Scenes.Random) -> P3World {
        let world = P3World(P3WorldDef(gravity: .zero))
        for i in 0..<31 {
            let turn = simd_quatf(angle: r.range(0, 3), axis: simd_normalize(vector(&r, 1) + V3(0, 2, 0)))
            let body = world.createBody(P3BodyDef(type: i % 3 == 0 ? .dynamic : .static, position: vector(&r, 6), rotation: turn))
            var shape = P3ShapeDef()
            shape.category = 1 << UInt32(i)
            switch i % 4 {
            case 0: world.addShape(body, .sphere(radius: r.range(0.3, 1.5)), shape)
            case 1: world.addShape(body, .capsule(halfHeight: r.range(0.2, 2), radius: r.range(0.2, 0.8)), shape)
            case 2: world.addShape(body, .box(halfExtents: V3(r.range(0.2, 2), r.range(0.2, 2), r.range(0.2, 2))), shape)
            default: world.addShape(body, .mesh(vertices: [vector(&r, 2), vector(&r, 2), vector(&r, 2)], indices: [0, 1, 2]), shape)
            }
        }
        return world
    }

    func testRayFindsTheNearestOfManyShapes() {
        var r = P3Scenes.Random(13)
        let world = crowd(&r)
        var hits = 0
        for i in 0..<600 {
            let from = vector(&r, 14)
            var to = vector(&r, 14)
            if i % 5 == 0 { to[i % 3] = from[i % 3] }
            let single = (0..<31).compactMap { world.rayCastClosest(from: from, to: to, mask: 1 << UInt32($0)) }
            let hit = world.rayCastClosest(from: from, to: to)
            XCTAssertEqual(hit?.fraction, single.map(\.fraction).min())
            if let hit {
                hits += 1
                XCTAssertTrue(single.contains { $0.shape == hit.shape && $0.point == hit.point && $0.normal == hit.normal })
            }
        }
        XCTAssertGreaterThan(hits, 100)
    }

    func testSweptShapeStopsAtTheFirstOfManyShapes() {
        var r = P3Scenes.Random(14)
        let world = crowd(&r)
        var hits = 0, clear = 0, touched: [Int32] = []
        for i in 0..<300 {
            let shape: P3QueryShape = i % 3 == 0 ? .sphere(radius: 0.4) : i % 3 == 1 ? .capsule(halfHeight: 0.6, radius: 0.3) : .box(halfExtents: V3(0.5, 0.3, 0.7))
            let start = P3Transform(p: vector(&r, 14), q: simd_quatf(angle: r.range(0, 3), axis: V3(0, 0, 1)))
            var path = (vector(&r, 6) - start.p) * r.range(0.4, 1.6)
            if i % 4 == 0 { path[i % 3] = 0 }
            let single = (0..<31).compactMap { world.shapeCast(shape, from: start, translation: path, mask: 1 << UInt32($0)) }
            let hit = world.shapeCast(shape, from: start, translation: path)
            XCTAssertEqual(hit?.fraction, single.map(\.fraction).min())
            if let hit { XCTAssertTrue(single.contains { $0.shape == hit.shape && $0.point == hit.point && $0.normal == hit.normal }) }
            if hit == nil { clear += 1 } else { hits += 1 }
            let free = (hit?.fraction ?? 1) - 0.002
            for step in 0..<40 where free > 0 {
                world.overlap(shape, at: P3Transform(p: start.p + path * (free * Float(step) / 39), q: start.q), &touched)
                XCTAssertEqual(touched, [], "cast \(i), step \(step)")
            }
        }
        XCTAssertGreaterThan(hits, 100)
        XCTAssertGreaterThan(clear, 30)
    }

    func testSweptShapeFindsATargetFarFromTheOrigin() throws {
        for distance: Float in [0, 1_000, 1_000_000, 10_000_000, -10_000_000] {
            for type in [P3BodyType.static, .dynamic] {
                let world = P3World(P3WorldDef(gravity: .zero))
                let target = world.addShape(world.createBody(P3BodyDef(type: type, position: V3(distance, 0, 0))), .sphere(radius: 0.4))
                for drift: Float in [-1, 1] {
                    let hit = try XCTUnwrap(world.shapeCast(.sphere(radius: 0.4), from: P3Transform(p: V3(distance, 4, 0)), translation: V3(drift, -16, 0)), "\(distance) \(drift)")
                    XCTAssertEqual(hit.shape, target)
                    XCTAssertEqual(hit.fraction, 0.2, accuracy: 0.01)
                }
            }
        }
    }

    func testRayMeetsAHeightfieldWhereItMeetsItsTriangles() {
        var r = P3Scenes.Random(15)
        let columns = 9, rows = 7
        for cell in [V3(1, 1, 1), V3(-0.75, 2, 1.25), V3(1.5, -0.5, -1)] {
            let heights = (0..<(columns * rows)).map { _ in r.range(-1, 1) }
            let vertices = heights.enumerated().map { V3(Float($0 % columns), $1, Float($0 / columns)) * cell }
            var indices: [Int32] = []
            for z in 0..<(rows - 1) {
                for x in 0..<(columns - 1) {
                    let a = Int32(z * columns + x), b = a + 1, c = a + Int32(columns), d = c + 1
                    indices += [a, c, b, b, c, d]
                }
            }
            let field = P3World(), mesh = P3World()
            field.addShape(field.createBody(P3BodyDef(type: .static)), .heightfield(heights: heights, rows: rows, columns: columns, cellSize: cell))
            mesh.addShape(mesh.createBody(P3BodyDef(type: .static)), .mesh(vertices: vertices, indices: indices))
            let middle = V3(4, 0, 3) * cell
            var hits = 0
            for i in 0..<400 {
                let from = middle + vector(&r, 7) * V3(1, 0.4, 1)
                var to = middle + vector(&r, 7) * V3(1, 0.4, 1)
                if i % 5 == 0 { to[i % 3] = from[i % 3] }
                let a = field.rayCastClosest(from: from, to: to), b = mesh.rayCastClosest(from: from, to: to)
                XCTAssertEqual(a?.fraction, b?.fraction)
                XCTAssertEqual(a?.normal, b?.normal)
                XCTAssertEqual(a?.point, b?.point)
                if a != nil { hits += 1 }
            }
            XCTAssertGreaterThan(hits, 100)
        }
    }
}
