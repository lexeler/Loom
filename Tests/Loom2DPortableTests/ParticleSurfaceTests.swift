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

    private func projected(_ point: SIMD3<Float>, _ ring: [SIMD3<Float>], radius: Float) -> (place: SIMD3<Float>, isClear: Bool) {
        var inside = false, found: [(squared: Float, place: SIMD3<Float>)] = []
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count], offset = b - a
            if (a.y > point.y) != (b.y > point.y), point.x < a.x + offset.x * (point.y - a.y) / offset.y { inside.toggle() }
            let share = min(max(simd_dot(point - a, offset) / simd_length_squared(offset), 0), 1), near = a + share * offset
            found.append((simd_distance_squared(point, near), near + simd_normalize(SIMD3(offset.y, -offset.x, 0)) * radius))
        }
        found.sort { $0.squared < $1.squared }
        let isClear = found[1].squared - found[0].squared > 1e-4 && abs(found[0].squared - radius * radius) > 1e-4
        guard inside || found[0].squared < radius * radius else { return (point, isClear) }
        let delta = found[0].place - point, length = simd_length(delta)
        return (point + (length > radius * 3 ? delta * (radius * 3 / length) : delta), isClear)
    }

    func testARingMovesPointsLikeItsNearestEdgeAlsoAwayFromDepthZero() throws {
        var state: UInt64 = 11
        func unit() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24) * 2 - 1
        }
        var moved = 0, checked = 0
        for index in 0..<200 {
            let center = SIMD3(unit() * 3, unit() * 3, Float(index % 3))
            let body = ParticleBody(kind: .soft, center: center, size: SIMD3(2 + unit(), 2 + unit(), 1), count: 8 + index % 9), surface = try XCTUnwrap(ParticleSurface(body))
            for _ in 0..<50 {
                let point = center + SIMD3(unit() * 1.8, unit() * 1.8, 0), expected = projected(point, body.positions, radius: 0.2)
                guard expected.isClear else { continue }
                checked += 1
                XCTAssertLessThan(simd_distance(surface.project(point, radius: 0.2), expected.place), 1e-4, "\(point) \(center)")
                if expected.place != point { moved += 1 }
            }
        }
        XCTAssertGreaterThan(checked, 4_000)
        XCTAssertGreaterThan(moved, 1_500)
    }
}
