import LoomDeformables
import LoomSIMD
import XCTest

final class ParticleBodyTests: XCTestCase {
    func testParticlesPushOnlyTheirNeighbours() {
        var body = ParticleBody(kind: .particles, center: .zero, size: SIMD3(4, 4, 0), count: 16)
        for _ in 0..<240 { body.step(gravity: .zero) }
        for i in body.positions.indices {
            for j in body.positions.indices where j > i {
                XCTAssertGreaterThan(simd_distance(body.positions[i], body.positions[j]), body.radius * 1.98)
            }
        }
    }

    func testFluidKeepsItsCenterWithoutGravity() {
        var body = ParticleBody(kind: .fluid, center: SIMD3(1, 2, 0), size: SIMD3(1, 1, 0), count: 96)
        let start = body.positions, center = body.center
        for _ in 0..<240 { body.step(gravity: .zero) }
        XCTAssertNotEqual(body.positions, start)
        XCTAssertLessThan(simd_distance(body.center, center), 1e-3)
    }
}
