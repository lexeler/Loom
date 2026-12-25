import Foundation
import LoomSIMD

public struct Vertex3D: Equatable {
    public var x: Float, y: Float, z: Float
    public var normal: UInt32
    public var color: UInt32

    @inline(__always)
    init(_ p: F3, _ n: F3, _ color: UInt32) {
        let safe = n.x.isFinite && n.y.isFinite && n.z.isFinite ? n : F3(0, 1, 0)
        self.init(at: p, normal: Self.byte(safe.x) | Self.byte(safe.y) << 8 | Self.byte(safe.z) << 16, color: color)
    }

    @inline(__always)
    private static func byte(_ side: Float) -> UInt32 {
        let value = min(max(side, -1), 1) * 127, whole = Int32(value), rest = value - Float(whole)
        return UInt32(bitPattern: whole + (rest >= 0.5 ? 1 : rest <= -0.5 ? -1 : 0)) & 0xFF
    }

    @inline(__always)
    init(at p: F3, normal: UInt32, color: UInt32) {
        x = p.x; y = p.y; z = p.z
        self.normal = normal
        self.color = color
    }

    public var position: F3 { F3(x, y, z) }
}

public struct MeshData {
    public var vertices: [Vertex3D] = []
    public var indices: [UInt32] = []
    public var lo = F3(repeating: 0)
    public var hi = F3(repeating: 0)
    public var triangles: Int { indices.count / 3 }

    var isValidForUpload: Bool {
        !vertices.isEmpty && !indices.isEmpty && indices.count % 3 == 0
            && vertices.allSatisfy { abs($0.x) <= 1e9 && abs($0.y) <= 1e9 && abs($0.z) <= 1e9 }
            && indices.allSatisfy { Int($0) < vertices.count }
    }

    mutating func quad(_ a: F3, _ b: F3, _ c: F3, _ d: F3, _ n: F3, _ colors: (UInt32, UInt32, UInt32, UInt32), flip: Bool = false) {
        let first = Vertex3D(a, n, colors.0)
        quad(first, Vertex3D(at: b, normal: first.normal, color: colors.1), Vertex3D(at: c, normal: first.normal, color: colors.2),
             Vertex3D(at: d, normal: first.normal, color: colors.3), flip: flip)
    }

    mutating func quad(_ a: Vertex3D, _ b: Vertex3D, _ c: Vertex3D, _ d: Vertex3D, flip: Bool) {
        let base = UInt32(vertices.count), first = flip ? base + 1 : base, last = flip ? base : base + 3
        vertices.append(a)
        vertices.append(b)
        vertices.append(c)
        vertices.append(d)
        indices.append(first)
        indices.append(first + 1)
        indices.append(first + 2)
        indices.append(first)
        indices.append(first + 2)
        indices.append(last)
    }

    mutating func computeBounds() {
        guard let first = vertices.first else { return }
        var l = first.position, h = first.position
        for v in vertices {
            l = simd_min(l, v.position)
            h = simd_max(h, v.position)
        }
        lo = l
        hi = h
    }
}

public enum Primitives {
    static let white: UInt32 = 0xFFFF_FFFF

    public static func box() -> MeshData {
        var m = MeshData()
        let h: Float = 0.5
        let faces: [(F3, F3, F3)] = [
            (F3(1, 0, 0), F3(0, 0, -1), F3(0, 1, 0)), (F3(-1, 0, 0), F3(0, 0, 1), F3(0, 1, 0)),
            (F3(0, 1, 0), F3(1, 0, 0), F3(0, 0, -1)), (F3(0, -1, 0), F3(1, 0, 0), F3(0, 0, 1)),
            (F3(0, 0, 1), F3(1, 0, 0), F3(0, 1, 0)), (F3(0, 0, -1), F3(-1, 0, 0), F3(0, 1, 0)),
        ]
        for (n, u, v) in faces {
            let c = n * h
            m.quad(c - u * h - v * h, c + u * h - v * h, c + u * h + v * h, c - u * h + v * h, n, (white, white, white, white))
        }
        m.computeBounds()
        return m
    }

    public static func card() -> MeshData {
        var m = MeshData()
        let h: Float = 0.5
        m.quad(F3(-h, -h, 0), F3(h, -h, 0), F3(h, h, 0), F3(-h, h, 0), F3(0, 0, 1), (white, white, white, white))
        m.computeBounds()
        return m
    }

    public static func cardGrid(_ cells: Int) -> MeshData {
        var m = MeshData()
        let n = max(1, min(cells, 128))
        let step = 1 / Float(n)
        for j in 0 ..< n {
            for i in 0 ..< n {
                let x0 = -0.5 + Float(i) * step, x1 = x0 + step
                let y0 = -0.5 + Float(j) * step, y1 = y0 + step
                m.quad(F3(x0, y0, 0), F3(x1, y0, 0), F3(x1, y1, 0), F3(x0, y1, 0), F3(0, 0, 1), (white, white, white, white))
            }
        }
        m.computeBounds()
        return m
    }

    public static func plane() -> MeshData {
        var m = MeshData()
        let h: Float = 0.5
        m.quad(F3(-h, 0, h), F3(h, 0, h), F3(h, 0, -h), F3(-h, 0, -h), F3(0, 1, 0), (white, white, white, white))
        m.computeBounds()
        return m
    }

    public static func sphere(segments: Int = 24, rings: Int = 16) -> MeshData {
        var m = MeshData()
        guard (3...256).contains(segments), (2...256).contains(rings) else { return m }
        for r in 0...rings {
            let v = Float(r) / Float(rings)
            let phi = v * .pi
            for s in 0...segments {
                let u = Float(s) / Float(segments)
                let theta = u * 2 * .pi
                let n = F3(sin(phi) * cos(theta), cos(phi), sin(phi) * sin(theta))
                m.vertices.append(Vertex3D(n * 0.5, n, white))
            }
        }
        let row = UInt32(segments + 1)
        for r in 0..<UInt32(rings) {
            for s in 0..<UInt32(segments) {
                let a = r * row + s, b = a + row
                m.indices += [a, a + 1, b, a + 1, b + 1, b]
            }
        }
        m.computeBounds()
        return m
    }

    public static func cylinder(segments: Int = 24) -> MeshData {
        var m = MeshData()
        guard (3...256).contains(segments) else { return m }
        let h: Float = 0.5
        for s in 0...segments {
            let t = Float(s) / Float(segments) * 2 * .pi
            let n = F3(cos(t), 0, sin(t))
            m.vertices.append(Vertex3D(F3(n.x * 0.5, -h, n.z * 0.5), n, white))
            m.vertices.append(Vertex3D(F3(n.x * 0.5, h, n.z * 0.5), n, white))
        }
        for s in 0..<UInt32(segments) {
            let a = s * 2
            m.indices += [a, a + 1, a + 2, a + 1, a + 3, a + 2]
        }
        for (y, n) in [(h, F3(0, 1, 0)), (-h, F3(0, -1, 0))] {
            let center = UInt32(m.vertices.count)
            m.vertices.append(Vertex3D(F3(0, y, 0), n, white))
            for s in 0...segments {
                let t = Float(s) / Float(segments) * 2 * .pi
                m.vertices.append(Vertex3D(F3(cos(t) * 0.5, y, sin(t) * 0.5), n, white))
            }
            for s in 0..<UInt32(segments) {
                if y > 0 { m.indices += [center, center + s + 2, center + s + 1] } else { m.indices += [center, center + s + 1, center + s + 2] }
            }
        }
        m.computeBounds()
        return m
    }
}

public struct VoxelModel {
    public let sx: Int, sy: Int, sz: Int
    public private(set) var cells: [UInt8]
    public private(set) var palette: [UInt32]
    public private(set) var scale: Float

    @inline(__always)
    public func at(_ x: Int, _ y: Int, _ z: Int) -> UInt8 {
        guard x >= 0, y >= 0, z >= 0, x < sx, y < sy, z < sz else { return 0 }
        return cells[x + sx * (z + sz * y)]
    }

    public static let maxSide = 64

    public init?(_ v: Value3DSource) {
        guard v.size.count == 3, v.size.allSatisfy({ $0 >= 1 && $0 <= VoxelModel.maxSide }) else { return nil }
        sx = v.size[0]; sy = v.size[1]; sz = v.size[2]
        let total = sx * sy * sz
        guard !v.palette.isEmpty, v.palette.count <= 64, v.grid.utf8.count <= total * 8 else { return nil }
        palette = v.palette.map { c in
            let r = UInt32((c >> 16) & 255), g = UInt32((c >> 8) & 255), b = UInt32(c & 255)
            return r | g << 8 | b << 16 | 0xFF00_0000
        }
        scale = v.scale.isFinite && v.scale > 0 && v.scale <= 100 ? v.scale : 1.0 / 16
        var cells = [UInt8](repeating: 0, count: total)
        var i = 0
        var run = 0
        for u in v.grid.utf8 {
            if u >= 48 && u <= 57 {
                run = min(run * 10 + Int(u - 48), total + 1)
                continue
            }
            guard u >= 65 else { return nil }
            let index = Int(u - 65)
            guard index < palette.count else { return nil }
            let n = max(run, 1)
            run = 0
            guard i + n <= total else { return nil }
            if index != 0 { for k in i..<(i + n) { cells[k] = UInt8(index) } }
            i += n
        }
        guard i == total else { return nil }
        self.cells = cells
    }

    public init(sx: Int, sy: Int, sz: Int, cells: [UInt8], palette: [UInt32], scale: Float) {
        let dimension = 1...Self.maxSide
        guard dimension.contains(sx), dimension.contains(sy), dimension.contains(sz),
              cells.count == sx * sy * sz, (1...64).contains(palette.count),
              cells.allSatisfy({ Int($0) < palette.count }) else {
            self.sx = 0; self.sy = 0; self.sz = 0
            self.cells = []
            self.palette = []
            self.scale = 1
            return
        }
        self.sx = sx; self.sy = sy; self.sz = sz
        self.cells = cells
        self.palette = palette
        self.scale = scale.isFinite && scale > 0 && scale <= 100 ? scale : 1.0 / 16
    }
}

public struct Value3DSource {
    public var size: [Int]
    public var palette: [Int]
    public var grid: String
    public var scale: Float
}
