import XCTest
@testable import Loom2D

final class RayAndSweepTests: XCTestCase {
    private struct Numbers: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ (state >> 31)
        }
        mutating func point(_ size: Float) -> V2 {
            V2(.random(in: -size...size, using: &self), .random(in: -size...size, using: &self))
        }
    }

    private func world(_ workers: Int = 1) -> P2World {
        var definition = P2WorldDef()
        definition.gravity = .zero
        definition.workers = workers
        let world = P2World(definition)
        return world
    }

    func testRayFindsTheNearestOfManyShapes() {
        var numbers = Numbers(state: 7)
        let all = world()
        var alone: [P2World] = []
        for i in 0..<120 {
            let place = P2BodyDef(type: i % 3 == 0 ? .dynamic : .static, position: numbers.point(8))
            let shape: P2Geometry = i % 2 == 0 ? .circle(0.2) : i % 4 == 1 ? .box(0.5, 0.3) : .capsule(V2(-0.2, 0), V2(0.2, 0), radius: 0.15)
            alone.append(world())
            for target in [all, alone[i]] { target.addShape(target.createBody(place), shape) }
        }
        var hits = 0
        for _ in 0..<800 {
            let start = numbers.point(10), end = numbers.point(10)
            let expected = alone.compactMap { $0.rayCastClosest(from: start, to: end) }.min { $0.fraction < $1.fraction }
            let found = all.rayCastClosest(from: start, to: end)
            XCTAssertEqual(found?.fraction, expected?.fraction)
            XCTAssertEqual(found?.point, expected?.point)
            XCTAssertEqual(found?.normal, expected?.normal)
            if found != nil { hits += 1 }
        }
        XCTAssertGreaterThan(hits, 100)
    }

    func testFastBodyWithASensorStopsAtAThinPlate() {
        let world = world()
        world.addShape(world.createBody(P2BodyDef(type: .static)), .box(0.1, 6))
        let body = world.createBody(P2BodyDef(type: .dynamic, position: V2(-2, 0)))
        world.addShape(body, .circle(0.1))
        var sensor = P2ShapeDef(density: 0)
        sensor.sensor = true
        world.addShape(body, .circle(1), sensor)
        world.setLinearVelocity(body, V2(300, 0))
        world.step(1 / 60)
        XCTAssertEqual(world.position(body).x, -0.15, accuracy: 0.02)
    }

    private func bullets(_ workers: Int) -> [V2] {
        var numbers = Numbers(state: 3)
        let world = world(workers)
        for axis in 0..<2 {
            for side in [Float(-10.5), 10.5] {
                var center = V2.zero, half = V2(repeating: 11)
                center[axis] = side
                half[axis] = 0.5
                world.addShape(world.createBody(P2BodyDef(type: .static, position: center)), .box(2 * half.x, 2 * half.y))
            }
        }
        for _ in 0..<20 { world.addShape(world.createBody(P2BodyDef(type: .static, position: numbers.point(8))), .box(0.8, 0.8)) }
        let bodies = (0..<160).map { _ -> Int32 in
            var definition = P2BodyDef(type: .dynamic, position: numbers.point(9))
            definition.bullet = true
            definition.linearVelocity = numbers.point(40)
            let body = world.createBody(definition)
            world.addShape(body, .circle(0.1), P2ShapeDef(friction: 0, restitution: 1))
            return body
        }
        var fastest = 0
        for _ in 0..<240 {
            world.step(1 / 60)
            fastest = max(fastest, world.fast.count)
        }
        XCTAssertGreaterThan(fastest, 64)
        return bodies.map(world.position)
    }

    func testBulletsStopAtWallsTheSameWithAnyNumberOfWorkers() {
        let positions = bullets(1)
        XCTAssertGreaterThan(positions.filter { max(abs($0.x), abs($0.y)) < 10 }.count, 140)
        XCTAssertEqual(positions, bullets(4))
    }
}
