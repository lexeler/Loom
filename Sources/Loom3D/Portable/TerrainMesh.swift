import LoomSIMD

struct TerrainTile {
    let grid: TerrainGrid
    let x: Range<Int>
    let z: Range<Int>
    private let stride: Int
    private let halo: [Float]

    init(_ grid: TerrainGrid, chunk: Int) {
        self.grid = grid
        let side = TerrainGrid.chunkSide
        let left = (chunk % grid.chunksX) * side, back = (chunk / grid.chunksX) * side
        x = left..<min(left + side, grid.width)
        z = back..<min(back + side, grid.depth)
        stride = x.count + 3
        var samples: [Float] = []
        samples.reserveCapacity(stride * (z.count + 3))
        let heights = grid.samples!.heights
        let first = max(0, left - 1)
        let last = min(grid.width, x.upperBound + 1)
        for j in (back - 1)...(z.upperBound + 1) {
            let row = min(max(j, 0), grid.depth) * (grid.width + 1)
            if left == 0 { samples.append(heights[row]) }
            samples.append(contentsOf: heights[(row + first)...(row + last)])
            if x.upperBound == grid.width { samples.append(heights[row + grid.width]) }
        }
        if grid.blocks {
            let step = grid.step
            for i in samples.indices { samples[i] = (samples[i] / step).rounded() * step }
        }
        halo = samples
    }

    func height(_ i: Int, _ j: Int) -> Float {
        halo[(j - z.lowerBound + 1) * stride + i - x.lowerBound + 1]
    }

    func mesh() -> MeshData {
        if grid.blocks { return mesh(quads()) }
        var mesh = smooth()
        mesh.computeBounds()
        return mesh
    }

    private func mesh(_ quads: [Quad]) -> MeshData {
        var mesh = MeshData()
        for q in quads { q.append(to: &mesh, grid: grid) }
        mesh.computeBounds()
        return mesh
    }

    static let fullIndices = smoothIndices(width: TerrainGrid.chunkSide, depth: TerrainGrid.chunkSide)

    static let stripIndices: [UInt16] = {
        let side = TerrainGrid.chunkSide
        var indices: [UInt16] = []
        for x in Swift.stride(from: 0, to: side, by: 8) {
            for z in 0..<side {
                for i in x...min(side, x + 8) {
                    let a = UInt16(z * (side + 1) + i)
                    indices.append(a)
                    indices.append(a + UInt16(side + 1))
                }
                indices.append(UInt16.max)
            }
        }
        return indices
    }()

    private static func smoothIndices(width: Int, depth: Int) -> [UInt32] {
        var indices: [UInt32] = []
        indices.reserveCapacity(width * depth * 6)
        let row = UInt32(width + 1)
        for z in 0..<depth {
            for x in 0..<width {
                let a = UInt32(z * (width + 1) + x)
                indices.append(contentsOf: [a, a + row, a + 1, a + 1, a + row, a + row + 1])
            }
        }
        return indices
    }

    var fullSmooth: Bool {
        !grid.blocks && x.count == TerrainGrid.chunkSide && z.count == TerrainGrid.chunkSide
    }

    static let quadIndices: [UInt16] = {
        var indices: [UInt16] = []
        let capacity = TerrainGrid.chunkSide * TerrainGrid.chunkSide * 5
        indices.reserveCapacity(capacity * 6)
        for quad in 0..<capacity {
            let a = UInt16(quad * 4)
            indices.append(contentsOf: [a, a + 1, a + 2, a, a + 2, a + 3])
        }
        return indices
    }()

    private static let aoBytes = VoxelMesher.aoLevels.map { UInt32($0 * 255) }
    private enum Face: UInt32 {
        case top, right, left, front, back

        var normal: F3 {
            switch self {
            case .top: return F3(0, 1, 0)
            case .right: return F3(1, 0, 0)
            case .left: return F3(-1, 0, 0)
            case .front: return F3(0, 0, 1)
            case .back: return F3(0, 0, -1)
            }
        }
    }

    private struct Quad {
        let x0: Int, z0: Int, x1: Int, z1: Int
        let top: Float, bottom: Float
        let face: Face
        let levels: UInt8

        func append(to mesh: inout MeshData, grid: TerrainGrid) {
            let a = grid.point(x0, top, z0)
            let b = grid.point(face == .top ? x0 : x1, top, z1)
            let c = grid.point(x1, bottom, z1)
            let d = grid.point(face == .top ? x1 : x0, bottom, z0)
            let rgb = grid.color(top, up: face == .top ? 1 : 0)
            func color(_ shift: Int) -> UInt32 {
                (rgb & 0xFFFFFF) | TerrainTile.aoBytes[Int(levels >> shift & 3)] << 24
            }
            mesh.quad(a, b, c, d, face.normal, (color(0), color(2), color(4), color(6)))
        }
    }

    private struct Palette {
        private(set) var words: [UInt32] = []
        private var indices: [UInt32: UInt32] = [:]
        private var recent = [UInt64](repeating: .max, count: 64)

        mutating func index(of height: Float, _ grid: TerrainGrid) -> UInt32 {
            let bits = height.bitPattern, slot = Int((bits &* 0x9E37_79B1) >> 26), known = recent[slot]
            if known >> 32 == UInt64(bits) { return UInt32(truncatingIfNeeded: known) }
            let index = indices[bits] ?? UInt32(indices.count)
            if words.count == Int(index) * 3 {
                indices[bits] = index
                words.append(bits)
                words.append(grid.color(height, up: 1))
                words.append(grid.color(height, up: 0))
            }
            recent[slot] = UInt64(bits) << 32 | UInt64(index)
            return index
        }
    }

    func blockEntry() -> MeshEntry {
        let quads = quads()
        if quads.count <= 3 {
            let entry = MeshEntry(mesh(quads))
            entry.geometry = .terrain
            return entry
        }
        let side = TerrainGrid.chunkSide + 1
        var words: [UInt32] = []
        words.reserveCapacity(2 * side + 2 + quads.count * 2)
        for i in 0..<side { words.append(grid.point(x.lowerBound + i, 0, 0).x.bitPattern) }
        for j in 0..<side { words.append(grid.point(0, 0, z.lowerBound + j).z.bitPattern) }
        let ao = Self.aoBytes
        words.append(ao[0] | ao[1] << 8 | ao[2] << 16 | ao[3] << 24)
        words.append(UInt32(words.count + 1 + quads.count * 2))
        var palette = Palette()
        var low = Float.infinity, high = -Float.infinity
        for q in quads {
            let a = UInt32((q.x0 - x.lowerBound) | (q.z0 - z.lowerBound) << 6)
            let c = UInt32((q.x1 - x.lowerBound) | (q.z1 - z.lowerBound) << 6)
            words.append(a | c << 12 | q.face.rawValue << 24)
            words.append(palette.index(of: q.top, grid) | palette.index(of: q.bottom, grid) << 11 | UInt32(q.levels) << 24)
            low = min(low, q.bottom)
            high = max(high, q.top)
        }
        words.append(contentsOf: palette.words)
        let entry = MeshEntry(lo: grid.point(x.lowerBound, low, z.lowerBound), hi: grid.point(x.upperBound, high, z.upperBound), triangles: quads.count * 2)
        entry.geometry = .blockQuads
        entry.terrainWords = words
        return entry
    }

    private func smooth() -> MeshData {
        var m = MeshData()
        m.vertices = smoothVertices()
        m.indices = fullSmooth ? Self.fullIndices : Self.smoothIndices(width: x.count, depth: z.count)
        return m
    }

    static let smoothWordCount: Int = {
        let side = TerrainGrid.chunkSide + 1
        let pairs = (side * side + 1) / 2
        return 2 * side + 5 * pairs
    }()

    func appendSmooth(to words: inout [UInt32]) -> MeshEntry {
        for i in x.lowerBound...x.upperBound { words.append(grid.point(i, 0, 0).x.bitPattern) }
        for j in z.lowerBound...z.upperBound { words.append(grid.point(0, 0, j).z.bitPattern) }
        var low = Float.infinity, high = -Float.infinity
        let vertices = smoothVertices()
        for start in Swift.stride(from: 0, to: vertices.count, by: 2) {
            let a = vertices[start], b = vertices[min(start + 1, vertices.count - 1)]
            low = min(low, a.y, b.y)
            high = max(high, a.y, b.y)
            words.append(a.y.bitPattern)
            words.append(a.normal | a.color << 24)
            words.append((a.color >> 8 & 0xFFFF) | b.y.bitPattern << 16)
            words.append(b.y.bitPattern >> 16 | b.normal << 16)
            words.append(b.normal >> 16 | b.color << 8)
        }
        return MeshEntry(lo: grid.point(x.lowerBound, low, z.lowerBound), hi: grid.point(x.upperBound, high, z.upperBound),
                         triangles: x.count * z.count * 2)
    }

    func changedSmoothRows(original: [Float], _ visit: (Range<Int>) -> Void) {
        let columns = grid.width + 1
        let current = grid.samples!.heights
        let side = TerrainGrid.chunkSide + 1
        for j in z.lowerBound...z.upperBound {
            let row = j * columns
            let back = max(0, j - 1) * columns, front = min(grid.depth, j + 1) * columns
            var first = x.upperBound + 1, last = x.lowerBound - 1
            for i in x.lowerBound...x.upperBound {
                let index = row + i, left = row + max(0, i - 1), right = row + min(grid.width, i + 1)
                if current[index] != original[index] || current[left] != original[left] || current[right] != original[right] ||
                    current[back + i] != original[back + i] || current[front + i] != original[front + i] {
                    first = min(first, i)
                    last = i
                }
            }
            if first <= last {
                let start = (j - z.lowerBound) * side + first - x.lowerBound
                visit(start..<(start + 1 + last - first))
            }
        }
    }

    func appendEdit(original: [Float], source: UInt32, packed: [UInt32], offset: Int, to edits: inout [UInt32]) {
        let side = TerrainGrid.chunkSide + 1
        let header = edits.count
        edits.append(source)
        edits.append(contentsOf: repeatElement(0, count: side))
        changedSmoothRows(original: original) { range in
            let x = range.lowerBound % side, z = range.lowerBound / side, end = x + range.count
            edits[header + 1 + z] = UInt32(x | end << 6 | (edits.count - header) << 12)
            let start = offset + 2 * side
            let first = start + range.lowerBound / 2 * 5
            let last = start + ((range.upperBound + 1) / 2) * 5
            edits.append(contentsOf: packed[first..<last])
        }
    }

    private func smoothVertices() -> [Vertex3D] {
        var vertices: [Vertex3D] = []
        vertices.reserveCapacity((x.count + 1) * (z.count + 1))
        for j in z.lowerBound...z.upperBound {
            let dz = grid.cell * (j == 0 || j == grid.depth ? 1 : 2), row = (j - z.lowerBound + 1) * stride + 1 - x.lowerBound
            for i in x.lowerBound...x.upperBound {
                let dx = grid.cell * (i == 0 || i == grid.width ? 1 : 2), at = row + i, h = halo[at]
                let n = simd_normalize(F3((halo[at - 1] - halo[at + 1]) / dx, 1, (halo[at - stride] - halo[at + stride]) / dz))
                vertices.append(Vertex3D(grid.point(i, h, j), n, grid.color(h, up: n.y)))
            }
        }
        return vertices
    }

    private var columns: [Float] {
        var columns = halo
        let last = x.count + 1, bottom = (z.count + 1) * stride
        for at in 0..<stride {
            if z.lowerBound == 0 { columns[at] = -.infinity }
            if z.upperBound == grid.depth { columns[bottom + at] = -.infinity }
        }
        for row in Swift.stride(from: 0, through: bottom, by: stride) {
            if x.lowerBound == 0 { columns[row] = -.infinity }
            if x.upperBound == grid.width { columns[row + last] = -.infinity }
        }
        return columns
    }

    @inline(__always)
    private static func level(_ a: Bool, _ b: Bool, _ diagonal: Bool) -> UInt8 {
        a && b ? 0 : 3 &- (a ? 1 : 0) &- (b ? 1 : 0) &- (diagonal ? 1 : 0)
    }

    private func quads() -> [Quad] {
        let width = x.count, columns = columns
        var quads: [Quad] = [], tops: [Float] = [], keys: [UInt8] = []
        tops.reserveCapacity(width * z.count)
        quads.reserveCapacity(width * z.count)
        keys.reserveCapacity(width * z.count)
        for j in z {
            let row = (j - z.lowerBound + 1) * stride + 1 - x.lowerBound
            for i in x {
                let at = row + i, h = columns[at], left = columns[at - 1], right = columns[at + 1]
                let back = columns[at - stride], backLeft = columns[at - stride - 1], backRight = columns[at - stride + 1]
                let front = columns[at + stride], frontLeft = columns[at + stride - 1], frontRight = columns[at + stride + 1]
                tops.append(h)
                if left == h, right == h, back == h, front == h, backLeft == h, backRight == h, frontLeft == h, frontRight == h {
                    keys.append(0xFF)
                    continue
                }
                keys.append(Self.level(left > h, back > h, backLeft > h) | Self.level(left > h, front > h, frontLeft > h) << 2
                    | Self.level(right > h, front > h, frontRight > h) << 4 | Self.level(right > h, back > h, backRight > h) << 6)
                if let levels = Self.wall(h, left, frontLeft, backLeft) {
                    quads.append(Quad(x0: i, z0: j + 1, x1: i, z1: j, top: h, bottom: left, face: .left, levels: levels))
                }
                if let levels = Self.wall(h, right, backRight, frontRight) {
                    quads.append(Quad(x0: i + 1, z0: j, x1: i + 1, z1: j + 1, top: h, bottom: right, face: .right, levels: levels))
                }
                if let levels = Self.wall(h, back, backLeft, backRight) {
                    quads.append(Quad(x0: i, z0: j, x1: i + 1, z1: j, top: h, bottom: back, face: .back, levels: levels))
                }
                if let levels = Self.wall(h, front, frontRight, frontLeft) {
                    quads.append(Quad(x0: i + 1, z0: j + 1, x1: i, z1: j + 1, top: h, bottom: front, face: .front, levels: levels))
                }
            }
        }
        var rows = MeshRows(width: width, height: z.count, open: 1 << UInt64(width) - 1)
        rows.merge { [tops, keys] in keys[$0] == keys[$1] && tops[$0] == tops[$1] } visit: { i, j, w, h in
            let cell = j * width + i, x0 = x.lowerBound + i, z0 = z.lowerBound + j
            quads.append(Quad(x0: x0, z0: z0, x1: x0 + w, z1: z0 + h, top: tops[cell], bottom: tops[cell], face: .top, levels: keys[cell]))
        }
        return quads
    }

    @inline(__always)
    private static func wall(_ h: Float, _ low: Float, _ from: Float, _ to: Float) -> UInt8? {
        guard low < h, low.isFinite else { return nil }
        return level(from >= h, false, from > h) | level(to >= h, false, to > h) << 2 | level(to > low, true, to >= low) << 4 | level(from > low, true, from >= low) << 6
    }
}
