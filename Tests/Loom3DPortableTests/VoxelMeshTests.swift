import XCTest
import LoomSIMD
@testable import Loom3D
import LoomCore

final class VoxelMeshTests: XCTestCase {
    private struct Dice {
        var state: UInt64

        mutating func roll(_ sides: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % sides
        }
    }

    private struct Side: Equatable {
        let key: Int, height: Float
    }

    private func light(_ a: Bool, _ b: Bool, _ diagonal: Bool) -> Int {
        a && b ? 0 : [a, b, diagonal].filter { !$0 }.count
    }

    private func greedy(_ width: Int, _ height: Int, _ side: (Int, Int) -> Side?, _ visit: (Int, Int, Int, Int, Side) -> Void) {
        var left = (0..<height).map { j in (0..<width).map { side($0, j) } }
        for j in 0..<height {
            for i in 0..<width {
                guard let first = left[j][i] else { continue }
                var w = 1, h = 1
                while i + w < width && left[j][i + w] == first { w += 1 }
                while j + h < height && left[j + h][i..<i + w].allSatisfy({ $0 == first }) { h += 1 }
                for y in j..<j + h { for x in i..<i + w { left[y][x] = nil } }
                visit(i, j, w, h, first)
            }
        }
    }

    private func cellByCell(_ m: VoxelModel, ambientOcclusion: Bool = true) -> MeshData {
        var mesh = MeshData()
        let sides = SIMD3(m.sx, m.sy, m.sz), origin = F3(-Float(m.sx) / 2, 0, -Float(m.sz) / 2)
        func solid(_ p: SIMD3<Int>) -> Bool { m.at(p.x, p.y, p.z) != 0 }
        for axis in 0..<3 {
            let u = (axis + 1) % 3, v = (axis + 2) % 3
            for direction in [1, -1] {
                for slice in 0..<sides[axis] {
                    func side(_ i: Int, _ j: Int) -> Side? {
                        var cell = SIMD3(0, 0, 0), next = cell
                        (cell[axis], cell[u], cell[v]) = (slice, i, j)
                        next = cell
                        next[axis] += direction
                        guard solid(cell), !solid(next) else { return nil }
                        var key = Int(m.at(cell.x, cell.y, cell.z))
                        for (corner, step) in [(-1, -1), (1, -1), (1, 1), (-1, 1)].enumerated() {
                            var a = next, b = next
                            a[u] += step.0
                            b[v] += step.1
                            var diagonal = a
                            diagonal[v] += step.1
                            key |= (ambientOcclusion ? light(solid(a), solid(b), solid(diagonal)) : 3) << (8 + 2 * corner)
                        }
                        return Side(key: key, height: 0)
                    }
                    greedy(sides[u], sides[v], side) { i, j, w, h, side in
                        var normal = F3.zero
                        normal[axis] = Float(direction)
                        let lights = (0..<4).map { side.key >> (8 + 2 * $0) & 3 }
                        let corners = [(i, j), (i + w, j), (i + w, j + h), (i, j + h)].enumerated().map { k, corner -> (F3, UInt32) in
                            var p = F3.zero
                            (p[axis], p[u], p[v]) = (Float(slice + max(direction, 0)), Float(corner.0), Float(corner.1))
                            return ((origin + p) * m.scale, m.palette[side.key & 255] & 0xFF_FFFF | UInt32(VoxelMesher.aoLevels[lights[k]] * 255) << 24)
                        }
                        let (a, b, c, d) = direction > 0 ? (corners[0], corners[1], corners[2], corners[3]) : (corners[0], corners[3], corners[2], corners[1])
                        mesh.quad(a.0, b.0, c.0, d.0, normal, (a.1, b.1, c.1, d.1), flip: lights[0] + lights[2] < lights[1] + lights[3])
                    }
                }
            }
        }
        mesh.computeBounds()
        return mesh
    }

    private func cellByCell(_ grid: TerrainGrid, _ x: Range<Int>, _ z: Range<Int>) -> MeshData {
        var mesh = MeshData()
        func column(_ i: Int, _ j: Int) -> Float { i < 0 || j < 0 || i >= grid.width || j >= grid.depth ? -.infinity : grid.sample(i, j) }
        func quad(_ corners: [(x: Int, z: Int, h: Float, light: Int)], _ normal: F3, _ h: Float, up: Float) {
            let colors = corners.map { grid.color(h, up: up) & 0xFF_FFFF | UInt32(VoxelMesher.aoLevels[$0.light] * 255) << 24 }
            let points = corners.map { grid.point($0.x, $0.h, $0.z) }
            mesh.quad(points[0], points[1], points[2], points[3], normal, (colors[0], colors[1], colors[2], colors[3]))
        }
        for j in z {
            for i in x {
                let h = column(i, j)
                for (dx, dz) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let low = column(i + dx, j + dz)
                    guard low.isFinite && low < h else { continue }
                    let ends = [-1, 1].map { end -> (x: Int, z: Int, top: Int, bottom: Int) in
                        let next = column(i + dx - end * dz, j + dz + end * dx)
                        return (i + (1 + dx - end * dz) / 2, j + (1 + dz + end * dx) / 2, light(next >= h, false, next > h), light(next > low, true, next >= low))
                    }
                    quad([(ends[0].x, ends[0].z, h, ends[0].top), (ends[1].x, ends[1].z, h, ends[1].top),
                          (ends[1].x, ends[1].z, low, ends[1].bottom), (ends[0].x, ends[0].z, low, ends[0].bottom)], F3(Float(dx), 0, Float(dz)), h, up: 0)
                }
            }
        }
        greedy(x.count, z.count, { i, j in
            let i = i + x.lowerBound, j = j + z.lowerBound, h = column(i, j)
            let lights = [(-1, -1), (-1, 1), (1, 1), (1, -1)].map { light(column(i + $0.0, j) > h, column(i, j + $0.1) > h, column(i + $0.0, j + $0.1) > h) }
            return Side(key: lights[0] | lights[1] << 2 | lights[2] << 4 | lights[3] << 6, height: h)
        }, { i, j, w, d, side in
            let i = i + x.lowerBound, j = j + z.lowerBound
            quad([(i, j, side.height, side.key & 3), (i, j + d, side.height, side.key >> 2 & 3), (i + w, j + d, side.height, side.key >> 4 & 3), (i + w, j, side.height, side.key >> 6 & 3)],
                 F3(0, 1, 0), side.height, up: 1)
        })
        mesh.computeBounds()
        return mesh
    }

    private func check(_ mesh: MeshData, _ expected: MeshData, _ name: String, line: UInt = #line) {
        XCTAssertEqual(mesh.vertices.count, expected.vertices.count, name, line: line)
        XCTAssertTrue(mesh.vertices == expected.vertices, name, line: line)
        XCTAssertTrue(mesh.indices == expected.indices, name, line: line)
        XCTAssertEqual([mesh.lo, mesh.hi], [expected.lo, expected.hi], name, line: line)
    }

    private func model(_ sx: Int, _ sy: Int, _ sz: Int, scale: Float = 0.37, _ fill: (Int, Int, Int) -> Int) -> VoxelModel {
        let cells = (0..<sx * sy * sz).map { UInt8(fill($0 % sx, $0 / (sx * sz), $0 / sx % sz)) }
        return VoxelModel(sx: sx, sy: sy, sz: sz, cells: cells, palette: (0..<64).map { UInt32($0) &* 0x9E37_79B1 }, scale: scale)
    }

    func testRandomModelsMatchTheCellByCellMesh() {
        var dice = Dice(state: 41)
        for round in 0..<150 {
            let (sx, sy, sz) = (1 + dice.roll(12), 1 + dice.roll(12), 1 + dice.roll(12))
            let full = 1 + dice.roll(8), colors = [1, 2, 63][dice.roll(3)], shaded = dice.roll(4) != 0
            let m = model(sx, sy, sz) { _, _, _ in dice.roll(8) < full ? 1 + dice.roll(colors) : 0 }
            check(VoxelMesher.mesh(m, ambientOcclusion: shaded), cellByCell(m, ambientOcclusion: shaded), "\(round): \(sx)x\(sy)x\(sz)")
        }
    }

    func testTheLargestSidesMatchTheCellByCellMesh() {
        for (sx, sy, sz) in [(64, 3, 2), (2, 64, 3), (3, 2, 64), (64, 64, 1), (1, 63, 64), (64, 1, 63)] {
            var dice = Dice(state: UInt64(sx * 64 + sy))
            for holes in [0, 40, 3] {
                let m = model(sx, sy, sz) { _, _, _ in holes > 0 && dice.roll(holes) == 0 ? 0 : 1 }
                check(VoxelMesher.mesh(m), cellByCell(m), "\(sx)x\(sy)x\(sz), \(holes)")
            }
        }
    }

    func testAQuadIsSplitAlongTheAskedDiagonal() {
        let corners = (0..<4).map { Vertex3D(F3(Float($0), 0, 0), F3(0, 1, 0), UInt32($0)) }
        var mesh = MeshData()
        for flip in [false, true] { mesh.quad(corners[0], corners[1], corners[2], corners[3], flip: flip) }
        XCTAssertEqual(mesh.vertices, corners + corners)
        XCTAssertEqual(mesh.indices, [0, 1, 2, 0, 2, 3, 5, 6, 7, 5, 7, 4])
    }

    func testBoundsCoverOnlyTheFilledCells() {
        let m = model(6, 5, 4, scale: 0.5) { x, y, z in (2...3).contains(x) && y == 1 && (0...1).contains(z) ? 7 : 0 }
        let mesh = VoxelMesher.mesh(m)
        XCTAssertEqual(mesh.triangles, 12)
        XCTAssertEqual(mesh.lo, F3(-0.5, 0.5, -1))
        XCTAssertEqual(mesh.hi, F3(0.5, 1, 0))
    }

    func testEmptyAndInvalidModelsHaveNoTriangles() {
        let invalid = VoxelModel(sx: 65, sy: 1, sz: 1, cells: Array(repeating: 1, count: 65), palette: [0, 1], scale: 1)
        for m in [model(3, 4, 5) { _, _, _ in 0 }, invalid] {
            let mesh = VoxelMesher.mesh(m)
            XCTAssertTrue(mesh.vertices.isEmpty && mesh.indices.isEmpty)
            XCTAssertEqual([mesh.lo, mesh.hi], [.zero, .zero])
        }
    }

    func testBlockTerrainMatchesTheCellByCellMesh() throws {
        var dice = Dice(state: 7)
        for round in 0..<40 {
            let width = 1 + dice.roll(round % 5 == 0 ? 40 : 9), depth = 1 + dice.roll(round % 5 == 1 ? 40 : 9), levels = 1 + dice.roll(5)
            let rows = (0...depth).map { _ in Value.list((0...width).map { _ in .double(Double(dice.roll(levels * 3)) * 0.17 - 1) }) }
            let grid = TerrainGrid(LoomRecord(["size": .list([.int(width), .int(depth)]), "cell": .double(0.3), "style": .string("blocks"),
                "height": .record(LoomRecord(["case": .string("grid"), "_0": .list(rows)])), "steep": .string("#884422"),
                "colors": .list([.list([.int(-1), .string("#112233")]), .list([.double(0.5), .string("#eeddcc")])])]), trust: .app)
            for chunk in 0..<grid.chunksX * grid.chunksZ {
                let tile = TerrainTile(grid, chunk: chunk), expected = cellByCell(grid, tile.x, tile.z), entry = tile.blockEntry()
                check(tile.mesh(), expected, "\(round): \(width)x\(depth), \(chunk)")
                XCTAssertEqual(entry.triangles, expected.triangles)
                XCTAssertEqual([entry.lo.y, entry.hi.y], [expected.lo.y, expected.hi.y])
                XCTAssertTrue(try XCTUnwrap(entry.rasterData).vertices == expected.vertices, "\(round): \(chunk)")
            }
        }
    }

    func testSmoothTerrainKeepsEveryVertexInItsWords() {
        for (width, depth) in [(32, 32), (5, 4), (1, 33)] {
            let grid = TerrainGrid(LoomRecord(["size": .list([.int(width), .int(depth)]), "cell": .double(0.7), "steep": .string("#ffaa00"),
                "height": .record(LoomRecord(["case": .string("noise"), "seed": .int(93), "amplitude": .int(9), "scale": .int(5)])),
                "colors": .list([-1, 0, 2, 5].map { .list([.int($0), .int(0x0F1E2D * ($0 + 2))]) })]), trust: .app)
            for chunk in 0..<grid.chunksX * grid.chunksZ {
                let tile = TerrainTile(grid, chunk: chunk), vertices = tile.mesh().vertices, row = tile.x.count + 1
                var words: [UInt32] = []
                let entry = tile.appendSmooth(to: &words)
                XCTAssertEqual(entry.lo.y, vertices.map(\.y).min())
                XCTAssertEqual(entry.hi.y, vertices.map(\.y).max())
                let pairs = words.dropFirst(tile.x.count + tile.z.count + 2)
                XCTAssertEqual(pairs.count, (vertices.count + 1) / 2 * 5)
                for (index, vertex) in vertices.enumerated() {
                    let i = index % row + tile.x.lowerBound, j = index / row + tile.z.lowerBound, h = grid.sample(i, j)
                    func slope(_ low: Float, _ high: Float, _ cells: Int) -> Float { (low - high) / (grid.cell * Float(cells)) }
                    let normal = simd_normalize(F3(slope(grid.sample(max(i - 1, 0), j), grid.sample(min(i + 1, width), j), i == 0 || i == width ? 1 : 2), 1,
                                                   slope(grid.sample(i, max(j - 1, 0)), grid.sample(i, min(j + 1, depth)), j == 0 || j == depth ? 1 : 2)))
                    XCTAssertEqual(vertex, Vertex3D(grid.point(i, h, j), normal, grid.color(h, up: normal.y)))
                    let pair = pairs.dropFirst(index / 2 * 5).prefix(5).map(UInt64.init)
                    let first = [pair[0], pair[1] & 0xFF_FFFF, pair[1] >> 24 | (pair[2] & 0xFFFF) << 8]
                    let second = [pair[2] >> 16 | (pair[3] & 0xFFFF) << 16, pair[3] >> 16 | (pair[4] & 0xFF) << 16, pair[4] >> 8]
                    XCTAssertEqual(index % 2 == 0 ? first : second, [vertex.y.bitPattern, vertex.normal, vertex.color & 0xFF_FFFF].map(UInt64.init))
                }
            }
        }
    }

    func testStopsBlendBetweenTheirHeights() {
        let grid = TerrainGrid(LoomRecord(["size": .list([.int(1), .int(1)]),
            "colors": .list([.list([.int(2), .string("#646464")]), .list([.int(0), .string("#000000")]), .list([.int(3), .string("#c80000")])])]), trust: .app)
        let red = [-1, 0, 0.5, 1, 2, 2.5, 3, 9].map { grid.color($0, up: 1) & 255 }
        XCTAssertEqual(red, [0, 0, 25, 50, 100, 150, 200, 200])
        XCTAssertEqual([2, 2.5, 3].map { grid.color($0, up: 1) >> 8 & 255 }, [100, 50, 0])
    }

    func testNormalsRoundToTheNearestStep() {
        let halves = (0..<128).flatMap { step -> [Float] in
            let half = (Float(step) + 0.5) / 127
            return [half.nextDown, half, half.nextUp]
        }
        for value in halves + (0...4000).map({ Float($0) / 3000 }) + [Float.greatestFiniteMagnitude, .leastNonzeroMagnitude] {
            for side in [value, -value] {
                let step = UInt32(UInt8(bitPattern: Int8((max(-1, min(1, side)) * 127).rounded())))
                XCTAssertEqual(Vertex3D(.zero, F3(side, 0, 0), 0).normal, step)
                XCTAssertEqual(Vertex3D(.zero, F3(0, side, side), 0).normal, step << 8 | step << 16)
            }
        }
        XCTAssertEqual(Vertex3D(.zero, F3(.nan, 0, 1), 0).normal, 127 << 8)
    }
}
