import LoomSIMD

public struct ParticleSurface {
    public let lower: SIMD3<Float>
    public let upper: SIMD3<Float>
    public let category: UInt32
    public let mask: UInt32

    private struct EdgeBlock {
        var ax = SIMD4<Float>(repeating: .nan)
        var ay = SIMD4<Float>(repeating: .nan)
        var ox = SIMD4<Float>(repeating: .nan)
        var oy = SIMD4<Float>(repeating: .nan)
        var ey = SIMD4<Float>(repeating: .nan)
        var invSq = SIMD4<Float>.zero
        var slope = SIMD4<Float>.zero
    }

    private struct FaceBlock {
        var nx = SIMD4<Float>.zero
        var ny = SIMD4<Float>.zero
        var nz = SIMD4<Float>.zero
        var d = SIMD4<Float>(repeating: Float.infinity)
    }

    private let edgeBlocks: [EdgeBlock]
    private let edgeNormals: [SIMD2<Float>]
    private let depth: Float
    private let faceBlocks: [FaceBlock]

    public init?(_ body: ParticleBody) {
        guard body.kind == .soft else { return nil }
        let points = body.positions
        (lower, upper) = body.bounds
        category = body.category
        mask = body.mask
        depth = points[0].z

        if body.triangles.isEmpty {
            let n = points.count
            var blocks = [EdgeBlock](repeating: EdgeBlock(), count: (n + 3) >> 2)
            var normals = [SIMD2<Float>](repeating: .zero, count: n)
            for i in 0..<n {
                let a = points[i]
                let b = points[i + 1 == n ? 0 : i + 1]
                let off = b - a
                let sq = simd_length_squared(off)
                let blk = i >> 2
                let lane = i & 3
                blocks[blk].ax[lane] = a.x
                blocks[blk].ay[lane] = a.y
                blocks[blk].ey[lane] = b.y
                blocks[blk].slope[lane] = off.y != 0 ? off.x / off.y : 0
                if sq > 1e-12 {
                    let invLen = 1 / sq.squareRoot()
                    blocks[blk].ox[lane] = off.x
                    blocks[blk].oy[lane] = off.y
                    blocks[blk].invSq[lane] = 1 / sq
                    normals[i] = SIMD2<Float>(off.y * invLen, -off.x * invLen)
                }
            }
            edgeBlocks = blocks
            edgeNormals = normals
            faceBlocks = []
        } else {
            let triCount = body.triangles.count
            var blocks = [FaceBlock](repeating: FaceBlock(), count: (triCount + 3) >> 2)
            var validCount = 0
            for face in body.triangles {
                let a = points[face.x], b = points[face.y], c = points[face.z]
                let cross = simd_cross(b - a, c - a)
                if simd_length_squared(cross) > 1e-12 {
                    let normal = simd_normalize(cross)
                    let blk = validCount >> 2
                    let lane = validCount & 3
                    blocks[blk].nx[lane] = normal.x
                    blocks[blk].ny[lane] = normal.y
                    blocks[blk].nz[lane] = normal.z
                    blocks[blk].d[lane] = simd_dot(a, normal)
                    validCount += 1
                }
            }
            let usedBlocks = (validCount + 3) >> 2
            if usedBlocks < blocks.count { blocks.removeLast(blocks.count - usedBlocks) }
            edgeBlocks = []
            edgeNormals = []
            faceBlocks = blocks
        }
    }

    public func overlaps(lower: SIMD3<Float>, upper: SIMD3<Float>, radius: Float) -> Bool {
        !any(self.lower - radius .> upper) && !any(self.upper + radius .< lower)
    }

    public func project(_ point: SIMD3<Float>, radius: Float) -> SIMD3<Float> {
        guard overlaps(lower: point, upper: point, radius: radius) else { return point }
        if !faceBlocks.isEmpty {
            let px = SIMD4<Float>(repeating: point.x)
            let py = SIMD4<Float>(repeating: point.y)
            let pz = SIMD4<Float>(repeating: point.z)
            let rad4 = SIMD4<Float>(repeating: radius)
            var separation = -Float.infinity
            var bestNX: Float = 0, bestNY: Float = 0, bestNZ: Float = 0
            var found = false
            for blk in faceBlocks {
                let dist = px * blk.nx + py * blk.ny + pz * blk.nz - blk.d
                if any(dist .> rad4) { return point }
                if dist.max() > separation {
                    for lane in 0..<4 where dist[lane] > separation {
                        separation = dist[lane]
                        bestNX = blk.nx[lane]
                        bestNY = blk.ny[lane]
                        bestNZ = blk.nz[lane]
                        found = true
                    }
                }
            }
            guard found else { return point }
            return point + SIMD3<Float>(bestNX, bestNY, bestNZ) * min(radius - separation, radius * 3)
        }
        guard !edgeBlocks.isEmpty else { return point }
        let px = SIMD4<Float>(repeating: point.x)
        let py = SIMD4<Float>(repeating: point.y)
        let zero = SIMD4<Float>.zero
        let one = SIMD4<Float>(repeating: 1)
        var inside = false
        var distanceSquared = Float.infinity
        var closest = SIMD3<Float>(0, 0, depth)
        var bestIndex = -1
        for b in 0..<edgeBlocks.count {
            let blk = edgeBlocks[b]
            let crossY = (blk.ay .> py) .!= (blk.ey .> py)
            if any(crossY) {
                let hitX = blk.ax + blk.slope * (py - blk.ay)
                let hits = crossY .& (px .< hitX)
                if any(hits) {
                    if hits[0] { inside.toggle() }
                    if hits[1] { inside.toggle() }
                    if hits[2] { inside.toggle() }
                    if hits[3] { inside.toggle() }
                }
            }
            let dx = px - blk.ax
            let dy = py - blk.ay
            let t = simd_clamp((dx * blk.ox + dy * blk.oy) * blk.invSq, zero, one)
            let cx = blk.ax + t * blk.ox
            let cy = blk.ay + t * blk.oy
            let rx = px - cx
            let ry = py - cy
            let sq = rx * rx + ry * ry
            if any(sq .< SIMD4<Float>(repeating: distanceSquared)) {
                let base = b << 2
                for lane in 0..<4 where sq[lane] < distanceSquared {
                    distanceSquared = sq[lane]
                    closest.x = cx[lane]
                    closest.y = cy[lane]
                    bestIndex = base + lane
                }
            }
        }
        let aside = point.z - depth
        guard bestIndex >= 0, inside || distanceSquared + aside * aside < radius * radius else { return point }
        var delta = closest + SIMD3<Float>(edgeNormals[bestIndex], 0) * radius - point
        let length = simd_length(delta)
        if length > radius * 3 { delta *= radius * 3 / length }
        return point + delta
    }
}

package struct ParticleSurfaces {
    private let bounds: [(lower: SIMD4<Float>, upper: SIMD4<Float>)]
    private let surfaces: [ParticleSurface]
    private let radius: Float

    package init(_ surfaces: [ParticleSurface], radius: Float) {
        self.surfaces = surfaces
        self.radius = radius
        bounds = surfaces.map { (SIMD4($0.lower - radius, 0), SIMD4($0.upper + radius, 0)) }
    }

    package func project(_ point: SIMD3<Float>) -> SIMD3<Float> {
        var result = point, now = SIMD4(point, 0)
        for i in bounds.indices where !any((bounds[i].lower .> now) .| (bounds[i].upper .< now)) {
            result = surfaces[i].project(result, radius: radius)
            now = SIMD4(result, 0)
        }
        return result
    }
}
