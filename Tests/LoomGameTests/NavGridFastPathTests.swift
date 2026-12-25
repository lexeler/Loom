import XCTest
@testable import LoomGame

final class NavGridFastPathTests: XCTestCase {
    private func box(_ x: Float, _ z: Float, _ w: Float, _ d: Float, _ degrees: Float = 0) -> LoomNavShape {
        LoomNavShape(boxX: x, z: z, width: w, depth: d, degrees: degrees)!
    }

    private func circle(_ x: Float, _ z: Float, _ r: Float) -> LoomNavShape {
        LoomNavShape(circleX: x, z: z, radius: r)!
    }

    private func naiveClearance(_ grid: LoomNavGrid, blocked: [LoomNavShape], open: [LoomNavShape]) -> [Float] {
        var out = [Float](repeating: grid.cap, count: grid.cellCount)
        for j in 0..<grid.rows {
            let z = grid.centerZ(j)
            for i in 0..<grid.columns {
                let x = grid.centerX(i)
                var value = grid.cap
                for s in blocked {
                    let d = s.distance(x: x, z: z)
                    if d < value { value = d }
                }
                for s in open {
                    let depth = -s.distance(x: x, z: z)
                    if depth >= 0 && depth > value { value = depth }
                }
                out[j * grid.columns + i] = value
            }
        }
        return out
    }

    func testNearAxialWideRotatedBoxesMatchNaiveClearance() throws {
        let angles: [Float] = [0.00005, -0.00005, 89.99995, 90.00005, 179.99995, 0.0001, 90.0001, 0.06, 89.94]
        let g = try XCTUnwrap(LoomNavGrid(originX: -4, originZ: -4, sizeX: 8, sizeZ: 8, cell: 0.25))
        for angle in angles {
            let wide = box(0, 0, 200_000, 0.4, angle)
            g.update(blocked: [wide], open: [])
            let expected = naiveClearance(g, blocked: [wide], open: [])
            for idx in 0..<g.cellCount {
                XCTAssertEqual(g.clearance[idx], expected[idx], accuracy: 1e-3, "angle \(angle) idx \(idx)")
            }
        }
    }

    func testNonPowerOfTwoCellsAndLargeCoordinatesMatchNaive() throws {
        for cell: Float in [0.1, 0.3, 0.6, 0.7] {
            let origin: Float = 50_000
            let size = cell * 16
            let g = try XCTUnwrap(LoomNavGrid(originX: origin, originZ: origin, sizeX: size, sizeZ: size, cell: cell))
            let shapes = [
                box(origin + size * 0.4, origin + size * 0.5, size * 0.3, cell * 1.4, 23),
                circle(origin + size * 0.75, origin + size * 0.35, cell * 1.8)
            ]
            g.update(blocked: shapes, open: [])
            let expected = naiveClearance(g, blocked: shapes, open: [])
            for idx in 0..<g.cellCount {
                XCTAssertEqual(g.clearance[idx], expected[idx], accuracy: 2e-2, "cell \(cell) idx \(idx)")
            }
            let free = g.nearestFree([origin + size * 0.1, origin + size * 0.1], radius: cell * 0.25)
            XCTAssertNotNil(free)
            if let free {
                XCTAssertGreaterThanOrEqual(g.clearance(at: free), cell * 0.25 - 1e-3)
            }
        }
    }

    func testPureAddWithDuplicatesAndManyOpenShapesMatchesFresh() throws {
        let g = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 64, sizeZ: 64, cell: 1))
        var opens: [LoomNavShape] = []
        for idx in 0..<120 {
            let x = Float((idx % 12) * 5 + 2)
            let z = Float((idx / 12) * 5 + 2)
            opens.append(circle(x, z, 1.2))
        }
        g.update(blocked: [], open: opens)
        let repeated = Array(repeating: box(32, 32, 6, 6), count: 35)
        g.update(blocked: repeated, open: opens)
        let fresh = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 64, sizeZ: 64, cell: 1))
        fresh.update(blocked: repeated, open: opens)
        XCTAssertEqual(g.clearance, fresh.clearance)
        XCTAssertEqual(g.path(from: [2, 2], to: [62, 62], radius: 0.25), fresh.path(from: [2, 2], to: [62, 62], radius: 0.25))
    }

    func testCachedComponentPathsAndMonotonicReachability() throws {
        let walls = [box(0, -9, 1, 16), box(0, 9, 1, 16)]
        let g = try XCTUnwrap(LoomNavGrid(originX: -16, originZ: -16, sizeX: 32, sizeZ: 32, cell: 1))
        g.update(blocked: walls, open: [])

        let p1 = try XCTUnwrap(g.path(from: [-8, 0], to: [8, 0], radius: 0.2))
        let p2 = try XCTUnwrap(g.path(from: [-8, 2], to: [8, -2], radius: 0.2))
        XCTAssertTrue(p1.reached)
        XCTAssertTrue(p2.reached)

        XCTAssertTrue(g.reachable(from: [-8, 0], to: [8, 0], radius: 0.2))
        XCTAssertTrue(g.reachable(from: [-8, 0], to: [8, 0], radius: 0.1))
        XCTAssertFalse(g.reachable(from: [-8, 0], to: [8, 0], radius: 1.2))

        let ring = [box(8, 0, 6, 0.6), box(8, 4, 6, 0.6), box(5.3, 2, 0.6, 4.6), box(10.7, 2, 0.6, 4.6)]
        g.update(blocked: ring, open: [])
        let u1 = try XCTUnwrap(g.path(from: [-10, 2], to: [8, 2], radius: 0.25))
        let u2 = try XCTUnwrap(g.path(from: [-10, 2], to: [8, 2], radius: 0.25))
        XCTAssertFalse(u1.reached)
        XCTAssertEqual(u1, u2)
    }

    func testRadixQueueEqualFPlateauMatchesOpenGridPath() throws {
        let g = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 96, sizeZ: 96, cell: 1))
        let baffle = [box(48, 40, 1, 70), box(24, 56, 1, 70), box(72, 56, 1, 70)]
        g.update(blocked: baffle, open: [])
        let first = try XCTUnwrap(g.path(from: [4, 4], to: [92, 92], radius: 0.25, maxExpanded: 20_000))
        let second = try XCTUnwrap(g.path(from: [4, 4], to: [92, 92], radius: 0.25, maxExpanded: 20_000))
        XCTAssertTrue(first.reached)
        XCTAssertEqual(first, second)
        let reverse = try XCTUnwrap(g.path(from: [92, 92], to: [4, 4], radius: 0.25, maxExpanded: 20_000))
        XCTAssertTrue(reverse.reached)
    }

    func testWordBoundaryGridsAndNonFiniteInputs() throws {
        for (w, h) in [(1, 1), (9, 7), (8, 8), (13, 5), (17, 4), (13, 37)] {
            let g = try XCTUnwrap(LoomNavGrid(originX: -2, originZ: -3, sizeX: Float(w), sizeZ: Float(h), cell: 1))
            g.update(blocked: [], open: [])
            XCTAssertEqual(g.cellCount, w * h)
            XCTAssertTrue(g.reachable(from: [-1.5, -2.5], to: [Float(w) - 2.5, Float(h) - 3.5], radius: 0.1))
            XCTAssertNil(g.path(from: [.nan, 0], to: [0, 0], radius: 0.1))
            XCTAssertNil(g.nearestFree([.infinity, 0], radius: 0.1))
            XCTAssertFalse(g.reachable(from: [-.infinity, 0], to: [0, 0], radius: 0.1))
        }
        let g = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 16, sizeZ: 16, cell: 1))
        g.update(blocked: [box(8, 8, 2, 2)], open: [])
        XCTAssertEqual(g.nearestFree([1, 1], radius: 0.2), [1, 1])
        XCTAssertNotNil(g.nearestFree([8, 8], radius: 0.2))
        let emptyRect = g.cells(minX: .nan, maxX: .nan, minZ: 0, maxZ: 4)
        XCTAssertTrue(emptyRect.isEmpty)
    }

    func testLongSegmentAcrossMultipleBucketsWithOpenEmpty() throws {
        let g = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 64, sizeZ: 32, cell: 1))
        let midPost = box(32, 16, 0.5, 0.5)
        g.update(blocked: [midPost], open: [])
        XCTAssertFalse(g.segmentClear([2, 16], [62, 16], 0.2, g.clearance(at: [2, 16]), g.clearance(at: [62, 16])))
        XCTAssertTrue(g.segmentClear([2, 8], [62, 8], 0.2, g.clearance(at: [2, 8]), g.clearance(at: [62, 8])))
    }

    func testComponentCacheInvalidatesAfterUpdate() throws {
        let g = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 24, sizeZ: 24, cell: 1))
        g.update(blocked: [], open: [])
        XCTAssertTrue(g.reachable(from: [2, 12], to: [22, 12], radius: 0.25))
        _ = g.path(from: [2, 12], to: [22, 12], radius: 0.25)
        _ = g.path(from: [2, 12], to: [22, 12], radius: 0.25)
        g.update(blocked: [box(12, 12, 1, 24)], open: [])
        XCTAssertFalse(g.reachable(from: [2, 12], to: [22, 12], radius: 0.25))
        let blocked = try XCTUnwrap(g.path(from: [2, 12], to: [22, 12], radius: 0.25))
        XCTAssertFalse(blocked.reached)
    }

    func testNearestFreeFastPathRespectsOpenShapes() throws {
        let g = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 16, sizeZ: 16, cell: 1))
        let wall = box(8, 8, 16, 16)
        let hole = circle(8.5, 8.5, 0.7)
        g.update(blocked: [wall], open: [hole])
        XCTAssertEqual(g.nearestFree([8.5, 8.5], radius: 0.25), [8.5, 8.5])
    }
}
