import LoomSIMD

public enum VoxelMesher {
    static let aoLevels: [Float] = [0.55, 0.72, 0.87, 1.0]

    public static func mesh(_ m: VoxelModel, ambientOcclusion: Bool = true) -> MeshData {
        var quads: [VoxelQuad] = [], filled: [Range<Int>] = []
        for (axis, solid) in VoxelRows.solid(m).enumerated() {
            let rows = VoxelRows(m, axis: axis, solid: solid)
            guard let range = rows.filled else { return MeshData() }
            filled.append(range)
            rows.visit(ambientOcclusion: ambientOcclusion) { quads.append($0) }
        }
        return triangles(quads, m, filled)
    }

    private static func triangles(_ quads: [VoxelQuad], _ m: VoxelModel, _ filled: [Range<Int>]) -> MeshData {
        var mesh = MeshData()
        mesh.vertices.reserveCapacity(quads.count * 4)
        mesh.indices.reserveCapacity(quads.count * 6)
        let xs = (0...m.sx).map { (-Float(m.sx) / 2 + Float($0)) * m.scale }
        let ys = (0...m.sy).map { Float($0) * m.scale }
        let zs = (0...m.sz).map { (-Float(m.sz) / 2 + Float($0)) * m.scale }
        mesh.lo = F3(xs[filled[0].lowerBound], ys[filled[1].lowerBound], zs[filled[2].lowerBound])
        mesh.hi = F3(xs[filled[0].upperBound], ys[filled[1].upperBound], zs[filled[2].upperBound])
        let normals = (0..<6).map { face -> UInt32 in
            var n = F3.zero
            n[face / 2] = face % 2 == 0 ? 1 : -1
            return Vertex3D(.zero, n, 0).normal
        }
        let shades = aoLevels.map { UInt32($0 * 255) << 24 }
        for q in quads {
            let color = m.palette[Int(q.key & 0xFF)] & 0x00FF_FFFF, normal = normals[Int(q.face)], outward = q.face % 2 == 0
            let level = Int(q.slice) + (outward ? 1 : 0), i = Int(q.i), j = Int(q.j), farI = i + Int(q.w), farJ = j + Int(q.h)
            func corner(_ i: Int, _ j: Int, _ shift: UInt16) -> (vertex: Vertex3D, light: UInt16) {
                let p: F3
                switch q.face / 2 {
                case 0: p = F3(xs[level], ys[i], zs[j])
                case 1: p = F3(xs[j], ys[level], zs[i])
                default: p = F3(xs[i], ys[j], zs[level])
                }
                let light = q.key >> shift & 3
                return (Vertex3D(at: p, normal: normal, color: color | shades[Int(light)]), light)
            }
            let a = corner(i, j, 8), b = corner(farI, j, 10), c = corner(farI, farJ, 12), d = corner(i, farJ, 14)
            mesh.quad(a.vertex, outward ? b.vertex : d.vertex, c.vertex, outward ? d.vertex : b.vertex, flip: a.light + c.light < b.light + d.light)
        }
        return mesh
    }
}

private struct VoxelQuad {
    let face: UInt8, slice: UInt8
    let i: UInt8, j: UInt8, w: UInt8, h: UInt8
    let key: UInt16
}

private struct VoxelRows {
    let cells: [UInt8]
    let solid: [UInt64]
    let axis: Int, layers: Int, width: Int, height: Int
    let layerStep: Int, columnStep: Int, rowStep: Int

    init(_ m: VoxelModel, axis: Int, solid: [UInt64]) {
        let sides = [m.sx, m.sy, m.sz], steps = [1, m.sx * m.sz, m.sx], u = (axis + 1) % 3, v = (axis + 2) % 3
        cells = m.cells
        self.solid = solid
        self.axis = axis
        (layers, width, height) = (sides[axis], sides[u], sides[v])
        (layerStep, columnStep, rowStep) = (steps[axis], steps[u], steps[v])
    }

    var filled: Range<Int>? {
        guard let first = solid.firstIndex(where: { $0 != 0 }), let last = solid.lastIndex(where: { $0 != 0 }) else { return nil }
        return first / height..<last / height + 1
    }

    static func solid(_ m: VoxelModel) -> [[UInt64]] {
        var alongX = [UInt64](repeating: 0, count: m.sx * m.sz), alongY = [UInt64](repeating: 0, count: m.sy * m.sx), alongZ = [UInt64](repeating: 0, count: m.sz * m.sy)
        var block = [UInt64](repeating: 0, count: 64)
        for y in 0..<m.sy {
            for z in 0..<m.sz {
                var bits: UInt64 = 0
                let start = m.sx * (z + m.sz * y)
                for x in 0..<m.sx where m.cells[start + x] != 0 { bits |= 1 << UInt64(x) }
                block[z] = bits
                alongZ[z * m.sy + y] = bits
            }
            transpose(&block)
            for x in 0..<m.sx { alongY[y * m.sx + x] = block[x] }
            for k in 0..<64 { block[k] = 0 }
        }
        for z in 0..<m.sz {
            for y in 0..<m.sy { block[y] = alongZ[z * m.sy + y] }
            transpose(&block)
            for x in 0..<m.sx { alongX[x * m.sz + z] = block[x] }
            for k in 0..<64 { block[k] = 0 }
        }
        return [alongX, alongY, alongZ]
    }

    private static func transpose(_ rows: inout [UInt64]) {
        var step = 32, mask: UInt64 = 0xFFFF_FFFF
        while step > 0 {
            var k = 0
            while k < 64 {
                let swapped = (rows[k] >> UInt64(step) ^ rows[k + step]) & mask
                rows[k] ^= swapped << UInt64(step)
                rows[k + step] ^= swapped
                k = (k + step + 1) & ~step
            }
            step /= 2
            mask ^= mask << UInt64(step)
        }
    }

    func visit(ambientOcclusion: Bool, _ visit: (VoxelQuad) -> Void) {
        var rows = MeshRows(width: width, height: height), keys = [UInt16](repeating: 0, count: width * height)
        for direction in 0..<2 {
            for slice in 0..<layers {
                let next = direction == 0 ? slice + 1 : slice - 1, covered = next >= 0 && next < layers
                var any: UInt64 = 0
                for j in 0..<height {
                    rows.open[j] = solid[slice * height + j] & (covered ? ~solid[next * height + j] : .max)
                    any |= rows.open[j]
                }
                guard any != 0 else { continue }
                for j in 0..<height where rows.open[j] != 0 { paint(j, rows.open[j], slice, covered && ambientOcclusion ? next : nil, &keys) }
                rows.merge { keys[$0] == keys[$1] } visit: { i, j, w, h in
                    visit(VoxelQuad(face: UInt8(axis * 2 + direction), slice: UInt8(slice), i: UInt8(i), j: UInt8(j), w: UInt8(w), h: UInt8(h), key: keys[j * width + i]))
                }
            }
        }
    }

    private func paint(_ j: Int, _ open: UInt64, _ slice: Int, _ next: Int?, _ keys: inout [UInt16]) {
        let start = slice * layerStep + j * rowStep
        var row: UInt64 = 0, below: UInt64 = 0, above: UInt64 = 0
        if let next {
            row = solid[next * height + j]
            below = j > 0 ? solid[next * height + j - 1] : 0
            above = j + 1 < height ? solid[next * height + j + 1] : 0
        }
        let corners = [Self.light(row << 1, below, below << 1), Self.light(row >> 1, below, below >> 1),
                       Self.light(row >> 1, above, above >> 1), Self.light(row << 1, above, above << 1)]
        var bits = open
        while bits != 0 {
            let i = bits.trailingZeroBitCount
            var key = UInt16(cells[start + i * columnStep])
            for (k, corner) in corners.enumerated() {
                key |= UInt16(corner.low >> UInt64(i) & 1 | (corner.high >> UInt64(i) & 1) << 1) << UInt16(8 + 2 * k)
            }
            keys[j * width + i] = key
            bits &= bits - 1
        }
    }

    private static func light(_ a: UInt64, _ b: UInt64, _ diagonal: UInt64) -> (low: UInt64, high: UInt64) {
        (~(a | b | diagonal) | (a ^ b) & diagonal, ~(a & b | (a | b) & diagonal))
    }
}
