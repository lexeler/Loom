@testable import LoomDeformables
import LoomSIMD
import XCTest

final class ParticleReachTests: XCTestCase {
    private struct Generator {
        var state: UInt64

        mutating func unit() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24)
        }

        mutating func between(_ lower: Float, _ upper: Float) -> Float { lower + (upper - lower) * unit() }
        mutating func vector(_ size: Float, flat: Bool) -> SIMD3<Float> {
            SIMD3(between(-size, size), between(-size, size), flat ? 0 : between(-size, size))
        }
    }

    private func check(_ collider: ParticleCollider, _ point: SIMD3<Float>, from previous: SIMD3<Float>, radius: Float) -> Bool {
        let result = ParticleObstacles([collider], radius: radius).project(point, previous: previous)
        XCTAssertEqual(result, collider.project(point, previous: previous, radius: radius), "\(collider) \(point) \(previous) \(radius)")
        return ParticleReach(collider, radius: radius).isPassed(SIMD4(point, 0), from: SIMD4(previous, 0), moveSquared: simd_distance_squared(point, previous))
    }

    private func randomCollider(_ random: inout Generator, flat: Bool, oneWay: Bool = false) -> ParticleCollider {
        let axis = flat ? SIMD3<Float>(0, 0, 1) : simd_normalize(random.vector(1, flat: false) + SIMD3(0, 0, 2))
        let half = simd_abs(random.vector(2, flat: flat)) * SIMD3(random.unit() < 0.3 ? 20 : 1, random.unit() < 0.3 ? 0.01 : 1, 1)
        return ParticleCollider(center: random.vector(random.unit() < 0.2 ? 1000 : 3, flat: flat), half: half,
                                rotation: simd_quatf(angle: random.unit() < 0.3 ? 0 : random.between(-4, 4), axis: axis),
                                rounded: random.unit() < 0.5 ? 0 : random.unit(), oneWay: oneWay, is3D: !flat)
    }

    func testPointsNearTheSurfaceEndWhereTheContactLeavesThem() {
        var random = Generator(state: 1)
        var passed = 0, moved = 0
        for index in 0..<400 {
            let flat = index % 2 == 0
            let collider = randomCollider(&random, flat: flat)
            let radius = random.between(0.001, 0.3), shell = radius + collider.rounded
            for _ in 0..<250 {
                var local = random.vector(1.2, flat: flat) * (collider.half + shell)
                let axis = Int(random.unit() * (flat ? 2 : 3))
                let gap = 1 + random.between(-1, 1) * Float(sign: .plus, exponent: -Int(random.unit() * 24), significand: 1)
                local[axis] = (collider.half[axis] + shell * gap) * (random.unit() < 0.5 ? 1 : -1)
                let point = collider.center + collider.rotation.act(local)
                let step = random.vector([0, shell * 0.01, shell, 30][Int(random.unit() * 4)], flat: flat)
                if check(collider, point, from: point + step, radius: radius) { passed += 1 }
                if collider.project(point, previous: point + step, radius: radius) != point { moved += 1 }
            }
        }
        XCTAssertGreaterThan(passed, 10_000)
        XCTAssertGreaterThan(moved, 10_000)
    }

    func testPointsBesideALongTurnedBoxArePassedInsideItsBoundingSphere() {
        for angle: Float in [0, 0.2, -0.2] {
            let floor = ParticleCollider(center: SIMD3(100, 50, 0), half: SIMD3(40, 0.5, 0), rotation: simd_quatf(angle: angle, axis: SIMD3(0, 0, 1)))
            let above = floor.center + SIMD3(0, -15, 0)
            XCTAssertTrue(check(floor, above, from: above + SIMD3(0.1, 0.2, 0), radius: 0.5))
            XCTAssertFalse(check(floor, floor.center, from: floor.center, radius: 0.5))
        }
    }

    func testPointsJustOutsideTheShellStillTakeTheFullTest() {
        let still = simd_quatf(angle: 0, axis: SIMD3(0, 0, 1))
        let floor = ParticleCollider(center: .zero, half: SIMD3(40, 0.5, 0), rotation: still)
        for (gap, passes) in [(Float(0.001), false), (0.005, false), (0.02, true)] {
            for side: Float in [1, -1] {
                let point = SIMD3<Float>(0, side * (1 + gap), 0)
                XCTAssertEqual(check(floor, point, from: point, radius: 0.5), passes, "\(gap)")
            }
        }
    }

    func testLongMovesAreAlwaysSwept() {
        let wall = ParticleCollider(center: .zero, half: SIMD3(0.1, 2, 0), rotation: simd_quatf(angle: 0, axis: SIMD3(0, 0, 1)))
        XCTAssertFalse(check(wall, SIMD3(20, 0, 0), from: SIMD3(-20, 0, 0), radius: 0.1))
        XCTAssertFalse(check(wall, SIMD3(20, 0, 0), from: SIMD3(1, 0, 0), radius: 0.1))
    }

    func testOneWayPlatformsAndUnevenRotationsKeepTheirBoundingSphere() {
        let turned = simd_quatf(angle: 0.2, axis: SIMD3(0, 0, 1))
        let platform = ParticleCollider(center: .zero, half: SIMD3(40, 0.5, 0), rotation: turned, oneWay: true)
        let stretched = ParticleCollider(center: .zero, half: SIMD3(40, 0.5, 0), rotation: simd_quatf(vector: turned.vector * 1.01))
        for collider in [platform, stretched] {
            for y: Float in [-30, -10, 10, 30] {
                let point = SIMD3<Float>(0, y, 0)
                XCTAssertFalse(check(collider, point, from: point + SIMD3(0, 0.1, 0), radius: 0.5))
            }
            XCTAssertTrue(check(collider, SIMD3(0, 50, 0), from: SIMD3(0, 50, 0), radius: 0.5))
        }
    }

    func testAPushTowardsTheNextColliderIsNotPassed() {
        let still = simd_quatf(angle: 0, axis: SIMD3(0, 0, 1))
        let colliders = [ParticleCollider(center: .zero, half: SIMD3(1, 1, 0), rotation: still),
                         ParticleCollider(center: SIMD3(1.25, 0, 0), half: SIMD3(0.2, 3, 0), rotation: still)]
        let point = SIMD3<Float>(0.9, 0, 0)
        let first = colliders[0].project(point, previous: point, radius: 0.1), second = colliders[1].project(first, previous: point, radius: 0.1)
        XCTAssertGreaterThan(first.x, point.x)
        XCTAssertNotEqual(second, first)
        XCTAssertEqual(ParticleObstacles(colliders, radius: 0.1).project(point, previous: point), second)
    }

    func testSensorsReportWhoIsInside() {
        let still = simd_quatf(angle: 0, axis: SIMD3(0, 0, 1))
        let sensors = [ParticleSensor(key: 1, name: "near", shape: ParticleCollider(center: .zero, half: SIMD3(1, 1, 0), rotation: still)),
                       ParticleSensor(key: 2, name: "far", shape: ParticleCollider(center: SIMD3(0, 9, 0), half: SIMD3(40, 1, 0), rotation: still))]
        var body = ParticleBody(kind: .rope, center: .zero, size: SIMD3(1, 0.1, 0), count: 8)
        var tracker = ParticleSensorTracker(), events: [String] = []
        for _ in 0..<2 {
            tracker.track(body, sensors: sensors) { events.append("\($0) \($1)") }
            body.move(by: SIMD3(0, 9, 0))
        }
        XCTAssertEqual(events, ["near true", "far true", "near false"])
    }

    func testASensorHoldsTheBodiesWithAParticleInside() {
        var random = Generator(state: 2), inside = 0, outside = 0
        for index in 0..<2000 {
            let flat = index % 2 == 0
            let body = ParticleBody(kind: .rope, center: random.vector(4, flat: flat), size: SIMD3(random.between(0.2, 6), 0.1, 0), count: 8, is3D: !flat)
            let sensors = (0..<6).map { ParticleSensor(key: Int32($0 / 2), name: "\($0)", shape: randomCollider(&random, flat: flat, oneWay: $0 == 5)) }
            var tracker = ParticleSensorTracker(), entered: [String] = [], expected: [Int32: String] = [:]
            tracker.track(body, sensors: sensors) { name, _ in entered.append(name) }
            for sensor in sensors where expected[sensor.key] == nil {
                let isInside = body.positions.contains { sensor.shape.project($0, previous: $0, radius: body.radius) != $0 }
                if isInside { expected[sensor.key] = sensor.name }
            }
            XCTAssertEqual(entered, expected.sorted { $0.key < $1.key }.map(\.value))
            inside += expected.count
            outside += 3 - expected.count
        }
        XCTAssertGreaterThan(inside, 500)
        XCTAssertGreaterThan(outside, 500)
    }

    func testASensorIsTouchedWhenOneOfThePointsWouldBeMovedOutOfIt() {
        var random = Generator(state: 5)
        var touched = 0
        for index in 0..<1_500 {
            let flat = index % 2 == 0, shape = randomCollider(&random, flat: flat, oneWay: index % 5 == 0)
            let reach = shape.half + SIMD3(repeating: shape.rounded + 0.5)
            let place = shape.center + shape.rotation.act(random.vector(1.3, flat: flat) * reach)
            let body = ParticleBody(kind: .soft, center: place, size: SIMD3(random.between(0.2, 2), random.between(0.2, 2), 1), count: 24, is3D: !flat)
            let area = ParticleObstacles([shape], radius: body.radius)
            let expected = body.positions.contains { area.project($0, previous: $0) != $0 }
            var tracker = ParticleSensorTracker(), entered = false
            tracker.track(body, sensors: [ParticleSensor(key: 1, name: "area", shape: shape)]) { entered = $1 }
            XCTAssertEqual(entered, expected, "\(shape) \(place)")
            if expected { touched += 1 }
        }
        XCTAssertGreaterThan(touched, 200)
        XCTAssertLessThan(touched, 1_300)
    }
}
