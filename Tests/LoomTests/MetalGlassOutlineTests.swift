import Foundation
import LoomCore
import XCTest

final class MetalGlassOutlineTests: XCTestCase {
    func testIntersectionsMatchAComparisonOfEveryPair() throws {
        for seed in 1...12 {
            let points = (0..<(6 * seed)).map { i in [Double((i * i * 37 + seed * 11) % 101), Double((i * 53 + i * i * seed) % 89)] }
            let steps = [MetalGlassPathSDF.Step.move(points[0])] + points.dropFirst().map { .line($0) }
            let s = try XCTUnwrap(MetalGlassPathSDF.segments(steps))
            var expected = 0
            for i in stride(from: 0, to: s.count, by: 4) {
                for j in stride(from: i + 4, to: s.count, by: 4) {
                    let rx = s[i + 2] - s[i], ry = s[i + 3] - s[i + 1], sx = s[j + 2] - s[j], sy = s[j + 3] - s[j + 1]
                    let d = rx * sy - ry * sx, qx = s[j] - s[i], qy = s[j + 1] - s[i + 1]
                    guard d != 0 else { continue }
                    let t = (qx * sy - qy * sx) / d, u = (qx * ry - qy * rx) / d
                    if t > 1e-4, t < 1 - 1e-4, u > 1e-4, u < 1 - 1e-4 { expected += 1 }
                }
            }
            XCTAssertEqual(MetalGlassPathSDF.intersections(s, stoppingAt: .max), expected, "\(seed)")
        }
    }

    func testCurvesStartAndEndOnTheirPointsAndStayWithinTheTolerance() throws {
        let a = [3.0, 40], b = [60.0, -20], c = [90.0, 75], d = [140.0, 10]
        let quad = try XCTUnwrap(MetalGlassPathSDF.segments([.move(a), .quad(b, c), .close], tolerance: 0.1))
        let cubic = try XCTUnwrap(MetalGlassPathSDF.segments([.move(a), .cubic(b, c, d), .close], tolerance: 0.1))
        for (outline, end) in [(quad, c), (cubic, d)] {
            XCTAssertEqual(Array(outline.prefix(2)), a.map(Float.init))
            XCTAssertEqual(Array(outline.suffix(4)), (end + a).map(Float.init))
            let pieces = outline.count / 4 - 1
            for i in 0..<pieces {
                let t = (Double(i) + 0.5) / Double(pieces), u = 1 - t
                let curve = (0...1).map { axis -> Double in
                    if outline == quad { return u * u * a[axis] + 2 * u * t * b[axis] + t * t * c[axis] }
                    let first = u * u * u * a[axis] + 3 * u * u * t * b[axis]
                    return first + 3 * u * t * t * c[axis] + t * t * t * d[axis]
                }
                let middle = (0...1).map { Double(outline[i * 4 + $0] + outline[i * 4 + 2 + $0]) / 2 }
                XCTAssertLessThan(hypot(curve[0] - middle[0], curve[1] - middle[1]), 0.101)
            }
        }
    }
}
