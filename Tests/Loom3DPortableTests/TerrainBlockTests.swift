import XCTest
import LoomSIMD
@testable import Loom3D
import LoomCore

final class TerrainBlockTests: XCTestCase {
    private func terrain(width: Int, depth: Int, seed: Int) -> TerrainGrid {
        let rows: [Value] = (0...depth).map { j in
            .list((0...width).map { i in .double(Double((i / 3 * 7 + j / 2 * 5 + seed + i * j % 4 / 3) % 4)) })
        }
        let height = LoomRecord(["case": .string("grid"), "_0": .list(rows)])
        let size: [Value] = [.double(Double(width)), .double(Double(depth))]
        return TerrainGrid(LoomRecord(["size": .list(size), "height": .record(height), "style": .string("blocks")]), trust: .app)
    }

    private func level(_ grid: TerrainGrid, _ i: Int, _ j: Int, dx: Int, dz: Int) -> UInt32 {
        func isHigher(_ x: Int, _ z: Int) -> Bool {
            x >= 0 && z >= 0 && x < grid.width && z < grid.depth && grid.sample(x, z) > grid.sample(i, j)
        }
        let a = isHigher(i + dx, j), b = isHigher(i, j + dz)
        let index = a && b ? 0 : 3 - (a ? 1 : 0) - (b ? 1 : 0) - (isHigher(i + dx, j + dz) ? 1 : 0)
        return UInt32(VoxelMesher.aoLevels[index] * 255)
    }

    func testEveryBlockHasOneTopAndAWallToEachLowerNeighbour() {
        for (width, depth) in [(1, 1), (5, 9), (32, 32), (37, 33)] {
            let grid = terrain(width: width, depth: depth, seed: width)
            var tops = [Int](repeating: 0, count: width * depth)
            var walls: [String: Int] = [:]
            for chunk in 0..<(grid.chunksX * grid.chunksZ) {
                let tile = TerrainTile(grid, chunk: chunk)
                let mesh = tile.mesh()
                XCTAssertEqual(tile.blockEntry().triangles, mesh.triangles)
                for start in stride(from: 0, to: mesh.vertices.count, by: 4) {
                    let corners = mesh.vertices[start..<(start + 4)]
                    let left = Int(corners.map(\.x).min()! - grid.originX), right = Int(corners.map(\.x).max()! - grid.originX)
                    let back = Int(corners.map(\.z).min()! - grid.originZ), front = Int(corners.map(\.z).max()! - grid.originZ)
                    let low = corners.map(\.y).min()!, high = corners.map(\.y).max()!
                    guard left < right, back < front else {
                        walls["\(left) \(right) \(back) \(front) \(low) \(high)", default: 0] += 1
                        continue
                    }
                    let shades = corners.map { $0.color >> 24 }
                    for j in back..<front {
                        for i in left..<right {
                            tops[j * width + i] += 1
                            XCTAssertEqual(grid.sample(i, j), high)
                            XCTAssertEqual(shades, [level(grid, i, j, dx: -1, dz: -1), level(grid, i, j, dx: -1, dz: 1),
                                                    level(grid, i, j, dx: 1, dz: 1), level(grid, i, j, dx: 1, dz: -1)])
                        }
                    }
                }
            }
            XCTAssertEqual(tops, [Int](repeating: 1, count: width * depth))
            var expected: [String: Int] = [:]
            for j in 0..<depth {
                for i in 0..<width {
                    let high = grid.sample(i, j)
                    for (x, z, edge) in [(i - 1, j, "\(i) \(i) \(j) \(j + 1)"), (i + 1, j, "\(i + 1) \(i + 1) \(j) \(j + 1)"),
                                         (i, j - 1, "\(i) \(i + 1) \(j) \(j)"), (i, j + 1, "\(i) \(i + 1) \(j + 1) \(j + 1)")]
                    where x >= 0 && z >= 0 && x < width && z < depth && grid.sample(x, z) < high {
                        expected["\(edge) \(grid.sample(x, z)) \(high)", default: 0] += 1
                    }
                }
            }
            XCTAssertEqual(walls, expected)
        }
    }
}
