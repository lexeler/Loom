import XCTest
import LoomSIMD
@testable import Loom3DPhysics

final class DistancePrecisionTests: XCTestCase {
    func testSegmentOverTheMiddleOfALargePlate() {
        let segment = P3Proxy(segment: V3(0, 0.1, 0.18926), V3(0, 0.22932, -0.18926), radius: 0)
        let plate = P3Proxy(box: V3(50, 0.05, 50))
        let result = p3Distance(segment, plate, P3Transform())
        XCTAssertEqual(result.distance, 0.05, accuracy: 0.001)
        XCTAssertEqual(result.pointA.y, 0.1, accuracy: 0.001)
        XCTAssertEqual(result.pointB.y, 0.05, accuracy: 0.001)
    }

    func testSegmentsOverPlateDiagonalsAtSeveralScales() {
        var random = P3FuzzRandom(0x3262)
        for halfSize: Float in [5, 50, 100] {
            let plate = P3Proxy(box: V3(halfSize, 0.05, halfSize))
            for _ in 0..<256 {
                let first = V3(Float(random.int(-10...10)) / 10_000, Float(random.int(60...400)) / 1000, Float(random.int(-400...400)) / 1000)
                let second = V3(Float(random.int(-10...10)) / 10_000, Float(random.int(60...400)) / 1000, Float(random.int(-400...400)) / 1000)
                let segment = P3Proxy(segment: first, second, radius: 0)
                let result = p3Distance(segment, plate, P3Transform())
                XCTAssertEqual(result.distance, min(first.y, second.y) - 0.05, accuracy: 0.001, "\(halfSize) \(first) \(second)")
                XCTAssertEqual(result.pointB.y, 0.05, accuracy: 0.001)
                XCTAssertFalse(result.overlap)
            }
        }
    }

    func testPlateDistanceForReversedEndpointsAndProxyOrder() {
        let first = V3(0, 0.1, 0.18926), second = V3(0, 0.22932, -0.18926)
        let plate = P3Proxy(box: V3(50, 0.05, 50))
        for (a, b) in [(first, second), (second, first)] {
            let segment = P3Proxy(segment: a, b, radius: 0.02)
            for result in [p3Distance(segment, plate, P3Transform()), p3Distance(plate, segment, P3Transform())] {
                XCTAssertEqual(result.distance, 0.03, accuracy: 0.001)
                XCTAssertFalse(result.overlap)
            }
        }
    }

    func testCapsuleKeepsItsContactAtTheMiddleOfALargeFloor() {
        let world = P3World()
        let floor = world.addShape(world.createBody(P3BodyDef(type: .static)), .box(halfExtents: V3(50, 0.05, 50)))
        let poly = world.polys[world.shapes[floor].poly]
        var scratch = P3Scratch()
        let manifold = P3Collide.segmentPoly(V3(0, 0.1, 0.18926), V3(0, 0.22932, -0.18926), 0.05, world.geometryRows.view(poly), P3Transform(), &scratch)
        XCTAssertGreaterThan(manifold.count, 0)
        XCTAssertEqual(manifold.normal.y, -1, accuracy: 0.001)
        for i in 0..<manifold.count { XCTAssertEqual(manifold.point(i).separation, 0, accuracy: 0.001) }
    }
}
