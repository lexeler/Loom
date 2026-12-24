import LoomDeformables
import LoomSIMD
import XCTest

final class ParticleSurfaceTests: XCTestCase {
    func testSoftSurfaceProjectsAgainstTheCapturedRing() throws {
        var body = ParticleBody(kind: .soft, center: .zero, size: SIMD3(2, 1.5, 1), count: 16)
        let first = body.positions[0], second = body.positions[1]
        let edge = second - first
        let midpoint = (first + second) * 0.5
        let outward = simd_normalize(SIMD3(edge.y, -edge.x, 0))
        let radius: Float = 0.1
        let expected = midpoint + outward * radius
        let near = midpoint + outward * (radius * 0.25)
        let far = midpoint + outward * (radius * 2)
        let surface = try XCTUnwrap(ParticleSurface(body))
        body.move(by: SIMD3(5, 0, 0))

        XCTAssertLessThan(simd_distance(surface.project(near, radius: radius), expected), 1e-6)
        XCTAssertEqual(surface.project(far, radius: radius), far)
        XCTAssertEqual(simd_length(surface.project(.zero, radius: radius)), 3 * radius, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(ParticleSurface(body)).project(near, radius: radius), near)
    }

    func testSurfacesTogetherMoveAPointAsOneAfterTheOther() {
        var state: UInt64 = 3
        func unit() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24) * 2 - 1
        }
        var moved = 0
        for index in 0..<200 {
            let is3D = index % 2 == 1
            func place() -> SIMD3<Float> { SIMD3(unit() * 3, unit() * 3, is3D ? unit() * 3 : 0) }
            let surfaces = (0..<4).compactMap { _ in
                ParticleSurface(ParticleBody(kind: .soft, center: place(), size: SIMD3(3, 2, 2), count: 24, is3D: is3D))
            }
            let together = ParticleSurfaces(surfaces, radius: 0.2)
            for _ in 0..<50 {
                let point = place(), expected = surfaces.reduce(point) { $1.project($0, radius: 0.2) }
                XCTAssertEqual(together.project(point), expected)
                if expected != point { moved += 1 }
            }
        }
        XCTAssertGreaterThan(moved, 1000)
    }
}
