import XCTest
@testable import LoomGame

final class NavGridExactReachabilityTests: XCTestCase {
    func testOutsideDestinationsOnlyYieldPartialPaths() throws {
        let grid = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 4, sizeZ: 4, cell: 1))
        let start = SIMD2<Float>(2, 2)
        let targets: [SIMD2<Float>] = [SIMD2(5, 2), SIMD2(-1, 2), SIMD2(2, 5), SIMD2(2, -1)]
        for target in targets {
            let path = try XCTUnwrap(grid.path(from: start, to: target, radius: 0))
            XCTAssertFalse(path.reached)
            XCTAssertEqual(path.points.last, grid.clamp(target))
            XCTAssertFalse(grid.reachable(from: start, to: target, radius: 0))
        }
    }

    func testExactBoundaryRemainsReachableFromProjectedStart() throws {
        let grid = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 4, sizeZ: 4, cell: 1))
        let start = SIMD2<Float>(-1, 2)
        let target = SIMD2<Float>(4, 2)
        XCTAssertTrue(grid.reachable(from: start, to: target, radius: 0))
        let path = try XCTUnwrap(grid.path(from: start, to: target, radius: 0))
        XCTAssertTrue(path.reached)
        XCTAssertEqual(path.points.last, target)
    }

    private func splitStartGrid(extra: [LoomNavShape] = []) throws -> LoomNavGrid {
        let grid = try XCTUnwrap(LoomNavGrid(originX: 0, originZ: 0, sizeX: 5, sizeZ: 1, cell: 1))
        let obstacles = [
            try XCTUnwrap(LoomNavShape(circleX: 1, z: 0.5, radius: 0.08)),
            try XCTUnwrap(LoomNavShape(circleX: 2.65, z: 0.725, radius: 0.08))
        ]
        grid.update(blocked: obstacles + extra, open: [])
        return grid
    }

    func testFreeEndpointConnectsToMoreThanItsNearestComponent() throws {
        let a = SIMD2<Float>(0.8, 0.95), b = SIMD2<Float>(4.5, 0.5), radius: Float = 0.02
        for (start, target) in [(a, b), (b, a)] {
            let grid = try splitStartGrid()
            XCTAssertGreaterThan(grid.clearance(at: start), radius)
            XCTAssertGreaterThan(grid.clearance(at: target), radius)
            XCTAssertFalse(grid.segmentClear(start, target, radius, grid.clearance(at: start), grid.clearance(at: target)))
            let reachability = try splitStartGrid()
            for _ in 0..<2 { XCTAssertTrue(reachability.reachable(from: start, to: target, radius: radius)) }
            for _ in 0..<3 {
                let path = try XCTUnwrap(grid.path(from: start, to: target, radius: radius))
                XCTAssertTrue(path.reached)
                XCTAssertEqual(path.points.first, start)
                XCTAssertEqual(path.points.last, target)
                for (p, q) in zip(path.points, path.points.dropFirst()) {
                    XCTAssertTrue(grid.segmentClear(p, q, radius, grid.clearance(at: p), grid.clearance(at: q)))
                }
            }
        }
    }

    func testAlternateStartWithCachedRadiiAndExpansionLimit() throws {
        let grid = try splitStartGrid()
        let a = SIMD2<Float>(0.8, 0.95), b = SIMD2<Float>(4.5, 0.5), radius: Float = 0.02
        XCTAssertTrue(grid.reachable(from: b, to: a, radius: 0.01))
        XCTAssertTrue(grid.reachable(from: a, to: b, radius: radius))
        let largerRadius = try splitStartGrid()
        XCTAssertTrue(largerRadius.reachable(from: b, to: a, radius: 0.03))
        XCTAssertTrue(largerRadius.reachable(from: a, to: b, radius: radius))
        for limit in 1...4 {
            for candidate in [grid, try splitStartGrid()] {
                let path = try XCTUnwrap(candidate.path(from: a, to: b, radius: radius, maxExpanded: limit))
                XCTAssertLessThanOrEqual(candidate.lastExpanded, limit)
                XCTAssertEqual(path.reached, limit == 4)
            }
        }
    }

    func testPartialPathCanEndInAnAlternateVisibleComponent() throws {
        let wall = try XCTUnwrap(LoomNavShape(boxX: 3.5, z: 0.5, width: 0.1, depth: 1))
        let grid = try splitStartGrid(extra: [wall])
        let a = SIMD2<Float>(0.8, 0.95), b = SIMD2<Float>(4.5, 0.5), radius: Float = 0.02
        for _ in 0..<3 {
            let path = try XCTUnwrap(grid.path(from: a, to: b, radius: radius))
            XCTAssertFalse(path.reached)
            XCTAssertEqual(path.points.last, SIMD2<Float>(2.5, 0.5))
            for (p, q) in zip(path.points, path.points.dropFirst()) {
                XCTAssertTrue(grid.segmentClear(p, q, radius, grid.clearance(at: p), grid.clearance(at: q)))
            }
        }
        XCTAssertFalse(grid.reachable(from: a, to: b, radius: radius))
        XCTAssertFalse(grid.reachable(from: b, to: a, radius: radius))
        XCTAssertFalse(grid.reachable(from: a, to: SIMD2<Float>(3.5, 0.5), radius: radius))
    }
}
