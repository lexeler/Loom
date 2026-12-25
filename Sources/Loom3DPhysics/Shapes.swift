import Foundation
import LoomSIMD

public enum P3Geometry {
    case sphere(radius: Float)
    case box(halfExtents: V3)
    case capsule(halfHeight: Float, radius: Float)
    case hull(points: [V3])
    case mesh(vertices: [V3], indices: [Int32])
    case heightfield(heights: [Float], rows: Int, columns: Int, cellSize: V3)

    var isSolid: Bool {
        switch self {
        case .sphere, .box, .capsule, .hull: return true
        case .mesh, .heightfield: return false
        }
    }
}

public enum P3ShapeKind: UInt8 {
    case sphere = 0
    case capsule = 1
    case poly = 2
    case triangle = 3
    case heightfield = 4
}

struct P3Face {
    var first: Int32
    var count: Int32
}

struct P3Edge {
    var v1: Int32
    var v2: Int32
    var f1: Int32
    var f2: Int32
}

struct P3PolyData {
    var vStart: Int32
    var vCount: Int32
    var planeStart: Int32
    var fCount: Int32
    var faceStart: Int32
    var eStart: Int32
    var eCount: Int32
    var flat: Bool
    var isBox = false
    var centerAndRadius: SIMD4<Float>
    var centroid: V3 { V3(centerAndRadius.x, centerAndRadius.y, centerAndRadius.z) }
    var interiorRadius: Float { centerAndRadius.w }
}

let p3MaxPolyVertices = 64
let p3MaxPolyFaces = 2 * p3MaxPolyVertices

struct P3MassData {
    var mass: Float
    var center: V3
    var inertia: M3

    @inline(__always) var weight: SIMD4<Float> { SIMD4(mass * center, mass) }
}

struct P3HullBuild {
    var verts: [V3]
    var faces: [P3Face]
    var faceVerts: [Int32]
    var planes: [SIMD4<Float>]
    var edges: [P3Edge]
}

enum P3HullBuilder {
    private static let boxFaces = (0..<6).map { P3Face(first: $0 * 4, count: 4) }
    private static let boxFaceVerts: [Int32] = [
        1, 2, 6, 5, 0, 4, 7, 3,
        3, 7, 6, 2, 0, 1, 5, 4,
        4, 5, 6, 7, 0, 3, 2, 1,
    ]
    private static let boxEdges = edges(boxFaces, boxFaceVerts, corners: 8)

    static func box(_ h: V3) -> P3HullBuild {
        let verts: [V3] = [
            V3(-h.x, -h.y, -h.z), V3(h.x, -h.y, -h.z), V3(h.x, h.y, -h.z), V3(-h.x, h.y, -h.z),
            V3(-h.x, -h.y, h.z), V3(h.x, -h.y, h.z), V3(h.x, h.y, h.z), V3(-h.x, h.y, h.z),
        ]
        return P3HullBuild(verts: verts, faces: boxFaces, faceVerts: boxFaceVerts, planes: planes(verts, boxFaces, boxFaceVerts), edges: boxEdges)
    }

    @inline(__always) static var boxEdgeDirections: SIMD3<Int> { SIMD3(0, 1, 8) }

    static func triangleTemplate() -> (faces: [[Int32]], edges: [P3Edge]) {
        let faces: [[Int32]] = [[0, 1, 2], [0, 2, 1]]
        let edges = [P3Edge(v1: 0, v2: 1, f1: 0, f2: 1), P3Edge(v1: 1, v2: 2, f1: 0, f2: 1), P3Edge(v1: 2, v2: 0, f1: 0, f2: 1)]
        return (faces, edges)
    }

    private struct Side {
        var normal: V3
        var offset: Float
        var corners: UInt64
    }

    static func hull(_ input: [V3]) -> P3HullBuild? {
        var pts: ContiguousArray<V3> = []
        for p in input where p.x.isFinite && p.y.isFinite && p.z.isFinite {
            if !pts.contains(where: { lenSq3($0 - p) < 1e-8 }) { pts.append(p) }
            if pts.count >= p3MaxPolyVertices { break }
        }
        guard pts.count >= 4 else { return nil }
        var lo = pts[0], hi = pts[0]
        for p in pts { lo = vmin3(lo, p); hi = vmax3(hi, p) }
        let scale = max(len3(hi - lo), 1e-3)
        let eps = 1e-4 * scale, least = 1e-6 * scale * scale
        let n = pts.count
        var lanes = P3HullLanes()
        lanes.load(P3Rows(pts), n)
        var sides: ContiguousArray<Side> = []
        func meet(_ i: Int, _ j: Int, _ k: Int) {
            var normal = cross3(pts[j] - pts[i], pts[k] - pts[i])
            let l = len3(normal)
            if l < least { return }
            normal /= l
            var d = dot3(normal, pts[i])
            let found = lanes.sides(of: normal, d, eps)
            if found.above && found.below { return }
            if found.above { normal = -normal; d = -d }
            if sides.contains(where: { dot3($0.normal, normal) > 1 - 1e-5 && abs($0.offset - d) < eps }) { return }
            var on: UInt64 = 0
            forEach(lanes.corners(below: normal, d, within: 2 * eps, 2 * eps)?.close ?? 0) { m in
                if abs(dot3(normal, pts[m]) - d) <= eps { on |= 1 << UInt64(m) }
            }
            sides.append(Side(normal: normal, offset: d, corners: on))
        }
        if n > 12, vmax3(hi, -lo).max() < min(10 * scale, 1e6), let groups = P3HullWrap(pts, lanes, within: 50 * eps, eps)?.groups {
            var triples: ContiguousArray<Int> = []
            for group in groups { gather(group, pts, least, &triples) }
            lanes.thin(pts, 2 * eps, &triples)
            triples.sort()
            for t in triples { meet(t >> 12, t >> 6 & 63, t & 63) }
        } else {
            for i in 0..<n { for j in (i + 1)..<n { for k in (j + 1)..<n { meet(i, j, k) } } }
        }
        guard sides.count >= 4, sides.allSatisfy({ $0.corners.nonzeroBitCount > 2 }) else { return nil }
        var faces: [P3Face] = [], faceVerts: [Int32] = []
        faces.reserveCapacity(sides.count)
        faceVerts.reserveCapacity(4 * n)
        var turns: [(angle: Float, corner: Int32)] = []
        var kept: UInt64 = 0
        for side in sides {
            outline(side, pts, least, &turns)
            faces.append(P3Face(first: Int32(faceVerts.count), count: Int32(turns.count)))
            for turn in turns {
                faceVerts.append(turn.corner)
                kept |= 1 << UInt64(turn.corner)
            }
        }
        var verts: [V3] = [], places = [Int32](repeating: 0, count: n)
        verts.reserveCapacity(n)
        for side in sides {
            forEach(side.corners & kept) { m in
                places[m] = Int32(verts.count)
                verts.append(pts[m])
            }
            kept &= ~side.corners
        }
        for i in faceVerts.indices { faceVerts[i] = places[Int(faceVerts[i])] }
        return P3HullBuild(verts: verts, faces: faces, faceVerts: faceVerts, planes: planes(verts, faces, faceVerts), edges: edges(faces, faceVerts, corners: verts.count))
    }

    @inline(__always) private static func forEach(_ corners: UInt64, _ body: (Int) -> Void) {
        var rest = corners
        while rest != 0 {
            body(rest.trailingZeroBitCount)
            rest &= rest - 1
        }
    }

    private static func gather(_ group: UInt64, _ pts: ContiguousArray<V3>, _ least: Float, _ triples: inout ContiguousArray<Int>) {
        let first = pts[group.trailingZeroBitCount]
        var x = true, y = true, z = true
        forEach(group) { m in
            x = x && pts[m].x == first.x
            y = y && pts[m].y == first.y
            z = z && pts[m].z == first.z
        }
        let level = x || y || z
        var a = group
        while a != 0 {
            let i = a.trailingZeroBitCount
            a &= a - 1
            var b = a
            while b != 0 {
                let j = b.trailingZeroBitCount
                b &= b - 1
                var c = b
                while c != 0 {
                    let k = c.trailingZeroBitCount
                    c &= c - 1
                    triples.append(i << 12 | j << 6 | k)
                    if level && len3(cross3(pts[j] - pts[i], pts[k] - pts[i])) >= least { return }
                }
            }
        }
    }

    private static func outline(_ side: Side, _ pts: ContiguousArray<V3>, _ least: Float, _ turns: inout [(angle: Float, corner: Int32)]) {
        turns.removeAll(keepingCapacity: true)
        var c = V3.zero
        forEach(side.corners) { c += pts[$0] }
        c /= Float(side.corners.nonzeroBitCount)
        let (t1, t2) = tangentBasis(side.normal)
        forEach(side.corners) { m in
            let d = pts[m] - c
            turns.append((atan2(dot3(d, t2), dot3(d, t1)), Int32(m)))
        }
        turns.sort { $0.angle < $1.angle }
        var i = 0
        while turns.count > 3 && i < turns.count {
            let a = pts[Int(turns[i == 0 ? turns.count - 1 : i - 1].corner)], b = pts[Int(turns[i].corner)], c = pts[Int(turns[i + 1 == turns.count ? 0 : i + 1].corner)]
            if dot3(cross3(b - a, c - b), side.normal) < least {
                turns.remove(at: i)
                i = 0
            } else {
                i += 1
            }
        }
    }

    private static func planes(_ verts: [V3], _ faces: [P3Face], _ faceVerts: [Int32]) -> [SIMD4<Float>] {
        faces.map { face in
            let corners = Int(face.first)..<Int(face.first + face.count)
            var normal = V3.zero, c = V3.zero
            for i in corners { c += verts[Int(faceVerts[i])] }
            c /= Float(face.count)
            var a = verts[Int(faceVerts[corners.lowerBound])] - c
            let first = a
            for i in corners {
                let b = i + 1 == corners.upperBound ? first : verts[Int(faceVerts[i + 1])] - c
                normal += cross3(a, b)
                a = b
            }
            normal = norm3(normal)
            return SIMD4(normal, dot3(normal, c))
        }
    }

    private static func edges(_ faces: [P3Face], _ faceVerts: [Int32], corners: Int) -> [P3Edge] {
        var edges: [P3Edge] = [], owners = [Int32](repeating: -1, count: corners * corners)
        edges.reserveCapacity(faceVerts.count / 2)
        for (f, face) in faces.enumerated() {
            let first = Int(face.first), count = Int(face.count)
            for i in 0..<count {
                let a = faceVerts[first + i], b = faceVerts[first + (i + 1 == count ? 0 : i + 1)]
                let key = Int(min(a, b)) * corners + Int(max(a, b))
                if owners[key] >= 0 {
                    edges[Int(owners[key])].f2 = Int32(f)
                } else {
                    owners[key] = Int32(edges.count)
                    edges.append(P3Edge(v1: a, v2: b, f1: Int32(f), f2: -1))
                }
            }
        }
        for i in edges.indices where edges[i].f2 == -1 { edges[i].f2 = edges[i].f1 }
        return edges
    }

    @inline(__always) private static func moments(_ a: V3, _ b: V3, _ c: V3, _ p: V3, _ q: V3, _ r: V3) -> V3 {
        var sum = a * p + b * q + c * r
        sum = 2 * sum + a * q + p * b
        sum = sum + a * r + p * c
        return sum + b * r + q * c
    }

    static func mass(verts: ContiguousArray<V3>, _ corners: Range<Int>, faces: ContiguousArray<P3Face>, _ sides: Range<Int>, faceVerts: ContiguousArray<Int32>, density: Float) -> P3MassData {
        var c0 = V3.zero
        for i in corners { c0 += verts[i] }
        c0 /= Float(corners.count)
        @inline(__always) func arm(_ i: Int) -> V3 { verts[corners.lowerBound + Int(faceVerts[i])] - c0 }
        var volume: Float = 0
        var center = V3.zero, squares = V3.zero, products = V3.zero
        for side in sides {
            let first = Int(faces[side].first)
            let a = arm(first)
            var b = arm(first + 1)
            for i in 2..<Int(faces[side].count) {
                let c = arm(first + i)
                let det = dot3(a, cross3(b, c))
                let vol = det / 6
                volume += vol
                center += vol * (a + b + c) / 4
                squares += det / 120 * moments(a, b, c, a, b, c)
                products += det / 120 * moments(a, b, c, V3(a.y, a.z, a.x), V3(b.y, b.z, b.x), V3(c.y, c.z, c.x))
                b = c
            }
        }
        guard volume > 1e-9 else { return P3MassData(mass: 0, center: c0, inertia: M3(0)) }
        center /= volume
        let mass = density * volume
        var cov = M3(rows: [V3(squares.x, products.x, products.z), V3(products.x, squares.y, products.y), V3(products.z, products.y, squares.z)]) * density
        cov = cov - mass * outer(center, center)
        let tr = cov[0][0] + cov[1][1] + cov[2][2]
        let inertia = M3(diagonal: V3(repeating: tr)) - cov
        return P3MassData(mass: mass, center: center + c0, inertia: inertia)
    }

    static func outer(_ a: V3, _ b: V3) -> M3 {
        M3(columns: (a * b.x, a * b.y, a * b.z))
    }
}

enum P3Mass {
    static func sphere(_ r: Float, density: Float) -> P3MassData {
        let m = density * 4 / 3 * Float.pi * r * r * r
        return P3MassData(mass: m, center: .zero, inertia: M3(diagonal: V3(repeating: 0.4 * m * r * r)))
    }

    static func box(_ h: V3, density: Float) -> P3MassData {
        let m = density * 8 * h.x * h.y * h.z
        let s = h * 2
        return P3MassData(mass: m, center: .zero, inertia: M3(diagonal: V3(s.y * s.y + s.z * s.z, s.x * s.x + s.z * s.z, s.x * s.x + s.y * s.y) * (m / 12)))
    }

    static func capsule(halfHeight hh: Float, radius r: Float, density: Float) -> P3MassData {
        let cylH = 2 * hh
        let mc = density * Float.pi * r * r * cylH
        let ms = density * 4 / 3 * Float.pi * r * r * r
        let iy = mc * r * r / 2 + ms * 2 * r * r / 5
        let ixc = mc * (3 * r * r + cylH * cylH) / 12
        let ixs = ms * (2 * r * r / 5 + cylH * cylH / 4 + 3 * cylH * r / 8)
        let ix = ixc + ixs
        return P3MassData(mass: mc + ms, center: .zero, inertia: M3(diagonal: V3(ix, iy, ix)))
    }

    static func transformed(_ m: P3MassData, _ xf: P3Transform) -> P3MassData {
        let r = M3(xf.q)
        let c = xf.apply(m.center)
        return P3MassData(mass: m.mass, center: c, inertia: r * m.inertia * r.transpose)
    }

    static func shift(_ inertia: M3, mass: Float, offset d: V3) -> M3 {
        inertia + mass * (M3(diagonal: V3(repeating: dot3(d, d))) - P3HullBuilder.outer(d, d))
    }
}
