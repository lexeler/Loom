import Foundation
@testable import LoomCore
import XCTest

final class DiscPlacementSkippingTests: XCTestCase {
    private func random(_ seed: Int) -> Double { LoomDiscPlacement.noise(seed) }

    private func placement(_ i: Int, unit: Double = 1) -> LoomDiscPlacement {
        var seed = i * 1009
        func next(_ limit: Double) -> Double {
            seed += 1
            return random(seed) * limit
        }
        var xs: [Double] = [], ys: [Double] = [], rects: [Double] = [], discs: [Double] = []
        for _ in 0..<150 {
            xs.append(next(100) * unit)
            ys.append(next(60) * unit)
        }
        for _ in 0..<(i % 4) {
            for limit in [70, 40, 25, 15] as [Double] { rects.append(next(limit) * unit) }
        }
        for _ in 0..<(i % 7) {
            discs.append(next(100) * unit)
            discs.append(next(60) * unit)
            discs.append(next(1.5))
        }
        return LoomDiscPlacement(width: 100 * unit, height: 60 * unit, xs: xs, ys: ys, rects: rects, discs: discs)
    }

    private func rectDistances(_ p: LoomDiscPlacement, _ x: Double, _ y: Double) -> [Double] {
        stride(from: 0, to: p.rects.count, by: 4).map { i in
            let minX = p.rects[i], minY = p.rects[i + 1]
            let nearX = min(max(x, minX), minX + p.rects[i + 2]), nearY = min(max(y, minY), minY + p.rects[i + 3])
            return hypot(nearX - x, nearY - y)
        }
    }

    private func size(_ p: LoomDiscPlacement, _ i: Int, limit: Double, room: [Double], ease: [Double]) -> Double {
        let x = p.xs[i], y = p.ys[i]
        let edge = min(min(x, p.width - x), min(y, p.height - y))
        var size = min(limit, edge / room[0])
        size = min(size, rectDistances(p, x, y).reduce(Double.greatestFiniteMagnitude, min) / room[1])
        for k in stride(from: 0, to: p.discs.count, by: 3) {
            let distance = hypot(p.discs[k] - x, p.discs[k + 1] - y)
            size = min(size, distance / room[2] - p.discs[k + 2])
        }
        let gap = (edge - room[0] * size) / ease[2]
        return size * (ease[0] + ease[1] * min(1, max(0, gap)))
    }

    func testTheBestSizeIsFoundWithAndWithoutALowestSize() {
        for i in 0..<120 {
            for unit in [1, 1e-160, 1e150] as [Double] {
                let p = placement(i, unit: unit), room = [20 * unit, 18 * unit, 10 * unit], ease = [0.9, 0.1, 14 * unit]
                let sizes = p.xs.indices.map { size(p, $0, limit: 1.05, room: room, ease: ease) }
                for minimum in [-10, 0, 0.3, 0.8] as [Double] {
                    let found = p.best(limit: 1.05, minimum: minimum, room: room, ease: ease, terms: [.init(term: .size, weight: 2, times: 1)])
                    let expected = sizes.filter { $0 >= minimum }.max()
                    XCTAssertEqual(found?.2, expected, "\(i) \(unit) \(minimum)")
                }
            }
        }
    }

    func testTermsAfterALowScoreStillCount() {
        let room = [20.0, 18, 10], ease = [0.9, 0.1, 14]
        for i in 0..<120 {
            let p = placement(i)
            for (weight, times) in [(-1.0, 1.0), (1, 1), (-1, -1), (1, -1)] {
                let found = p.best(limit: 1.05, minimum: 0.1, room: room, ease: ease,
                                   terms: [.init(term: .distance(50, 30), weight: -0.5, times: 1), .init(term: .size, weight: weight, times: times),
                                           .init(term: .noise(i), weight: 30 * weight, times: times), .init(term: .distance(0, 0), weight: weight, times: times)])
                var best = -Double.greatestFiniteMagnitude, expected: Double?
                for k in p.xs.indices {
                    let x = p.xs[k], y = p.ys[k], size = size(p, k, limit: 1.05, room: room, ease: ease)
                    guard size >= 0.1 else { continue }
                    var score = -0.5 * hypot(x - 50, y - 30)
                    score += weight * size * times
                    score += 30 * weight * random(i + k) * times
                    score += weight * hypot(x, y) * times
                    if score > best { (best, expected) = (score, x) }
                }
                XCTAssertEqual(found?.0, expected, "\(i) \(weight) \(times)")
            }
        }
    }

    func testAPlaceOnTheLimitFitsAndOneInsideDoesNot() {
        let p = LoomDiscPlacement(width: 100, height: 60, xs: [30], ys: [20], rects: [33, 24, 10, 10], discs: [18, 15, 13])
        XCTAssertNotNil(p.nearest(0, 0, reach: hypot(30, 20), inset: 5, clearance: 5))
        XCTAssertNil(p.nearest(0, 0, reach: hypot(30, 20).nextDown, inset: 5, clearance: 5))
        XCTAssertNil(p.nearest(0, 0, reach: nil, inset: 5, clearance: 5.0.nextUp))
        let wider = LoomDiscPlacement(width: 100, height: 60, xs: [30], ys: [20], rects: [], discs: [18, 15, 13.0.nextUp])
        XCTAssertNil(wider.nearest(0, 0, reach: nil, inset: 5, clearance: 5))
    }
}
