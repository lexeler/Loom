@testable import Loom3D
import LoomSIMD
import XCTest

final class SurfaceMap3DTests: XCTestCase {
    private func corner(_ p: F3, _ uv: SIMD2<Float>, normal: F3 = F3(0, 0, 1)) -> RasterVertex3D {
        RasterVertex3D(clip: F4(0, 0, 0.5, 1), world: p, normal: normal, color: F4(1, 1, 1, 1), uv: uv, half: SIMD2(1, 1))
    }

    private func bent(_ points: [F3], _ uvs: [SIMD2<Float>], _ texel: F3, normal: F3 = F3(0, 0, 1), scale: Float = 1) -> F3 {
        let relief = RasterRelief3D(corner(points[0], uvs[0]), corner(points[1], uvs[1]), corner(points[2], uvs[2]))
        return simd_normalize(relief.normal(RasterQuad3D(F4(normal, 0)), RasterQuad3D(F4(texel, 0)), scale: scale)[0])
    }

    private func check(_ a: F3, _ b: F3, _ name: String = "", line: UInt = #line) { XCTAssertLessThan(simd_length(a - b), 1e-5, "\(name) \(a) \(b)", line: line) }

    private let points = [F3(0, 0, 0), F3(2, 0, 0), F3(0, 3, 0)]
    private let uvs = [SIMD2<Float>(0, 1), SIMD2<Float>(1, 1), SIMD2<Float>(0, 0)]

    func testRedLeansAlongUAndGreenUpTheImage() {
        check(bent(points, uvs, F3(0.5, 0.5, 1)), F3(0, 0, 1))
        check(bent(points, uvs, F3(1, 0.5, 0.5)), F3(1, 0, 0))
        let mirrored = uvs.map { SIMD2(1 - $0.x, $0.y) }, flipped = uvs.map { SIMD2($0.x, 1 - $0.y) }
        check(bent(points, mirrored, F3(1, 0.5, 0.5)), F3(-1, 0, 0), "mirrored")
        XCTAssertGreaterThan(bent(points, uvs, F3(0.5, 1, 0.5)).y, 0.999)
        XCTAssertLessThan(bent(points, flipped, F3(0.5, 1, 0.5)).y, -0.999)
    }

    func testTheOrderOfTheCornersDoesNotMatter() {
        let texel = F3(0.8, 0.3, 0.9), normal = simd_normalize(F3(0.2, -0.1, 1)), expected = bent(points, uvs, texel, normal: normal)
        for order in [[1, 2, 0], [2, 0, 1], [0, 2, 1], [2, 1, 0]] {
            check(bent(order.map { points[$0] }, order.map { uvs[$0] }, texel, normal: normal), expected, "\(order)")
        }
    }

    func testScaleFlattensTheRelief() {
        let texel = F3(0.9, 0.5, 0.9)
        check(bent(points, uvs, texel, scale: 0), F3(0, 0, 1))
        XCTAssertLessThan(bent(points, uvs, texel, scale: 0.5).x, bent(points, uvs, texel).x)
        XCTAssertLessThan(bent(points, uvs, texel, scale: -1).x, 0)
    }

    func testATriangleWithoutTextureAreaKeepsItsNormal() {
        let normal = simd_normalize(F3(0.3, 0.2, 1))
        check(bent(points, [.zero, .zero, .zero], F3(1, 0, 0.1), normal: normal), normal)
        check(bent([.zero, .zero, .zero], uvs, F3(1, 0, 0.1), normal: normal), normal)
    }

    func testMapsMultiplyTheFactorsOfTheMaterial() {
        let surface = RasterSurface3D(material: 2, roughness: 255, metalness: 255)
        let finish = RasterPolish3D(surface, roughness: F4(0, 0.2, 0.6, 1), metalness: F4(0, 0.4, 0.8, 1))
        for (i, step) in [0, 51, 153, 255].enumerated() {
            let plain = RasterSurface3D(material: 2, roughness: UInt8(step), metalness: 0)
            XCTAssertEqual(finish.gloss[i], plain.gloss, accuracy: 1e-6)
            XCTAssertEqual(finish.shininess[i], plain.shininess, accuracy: plain.shininess * 1e-5)
            XCTAssertEqual(finish.highlightEdge[i], plain.highlightEdge, accuracy: 1e-6)
        }
        XCTAssertEqual(finish.metalness, F4(0, 0.4, 0.8, 1))
    }
}
