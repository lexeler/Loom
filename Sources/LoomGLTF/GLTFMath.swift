import Foundation
import LoomSIMD

enum GLTFMath {
    static func tqs(_ t: GF3, _ r: GF4, _ s: GF3) -> GM4 {
        let rot = simd_float3x3(simd_quatf(vector: r))
        return GM4(columns: (
            GF4(rot.columns.0 * s.x, 0),
            GF4(rot.columns.1 * s.y, 0),
            GF4(rot.columns.2 * s.z, 0),
            GF4(t, 1)
        ))
    }

    static func normalized(_ q: GF4) -> GF4 {
        let l = simd_length(q)
        guard l.isFinite, l > 1e-6 else { return GF4(0, 0, 0, 1) }
        return q / l
    }

    static func decompose(_ m: GM4) -> (GF3, GF4, GF3) {
        let t = GF3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        let c0 = GF3(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let c1 = GF3(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let c2 = GF3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        var sx = simd_length(c0)
        let sy = simd_length(c1)
        let sz = simd_length(c2)
        if simd_determinant(simd_float3x3(c0, c1, c2)) < 0 { sx = -sx }
        let flat = [abs(sx), sy, sz].filter { $0 <= 1e-8 }.count
        guard flat <= 1, sx.isFinite, sy.isFinite, sz.isFinite else {
            return (t, GF4(0, 0, 0, 1), GF3(sx.isFinite ? sx : 0, sy.isFinite ? sy : 0, sz.isFinite ? sz : 0))
        }
        let x = c0 / sx, y = c1 / sy, z = c2 / sz
        let rot = simd_float3x3(
            abs(sx) > 1e-8 ? x : simd_cross(y, z),
            sy > 1e-8 ? y : simd_cross(z, x),
            sz > 1e-8 ? z : simd_cross(x, y)
        )
        let q = simd_quatf(rot).vector
        return (t, normalized(q), GF3(sx, sy, sz))
    }

    static func isFinite(_ m: GM4) -> Bool {
        let a = m.columns.0, b = m.columns.1, c = m.columns.2, d = m.columns.3
        let s = a + b + c + d
        return s.x.isFinite && s.y.isFinite && s.z.isFinite && s.w.isFinite
            && simd_reduce_max(simd_abs(a)).isFinite && simd_reduce_max(simd_abs(b)).isFinite
            && simd_reduce_max(simd_abs(c)).isFinite && simd_reduce_max(simd_abs(d)).isFinite
    }

    static func linearPart(_ m: GM4) -> simd_float3x3 {
        simd_float3x3(GF3(m.columns.0.x, m.columns.0.y, m.columns.0.z), GF3(m.columns.1.x, m.columns.1.y, m.columns.1.z), GF3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
    }

    static func isInvertible(_ m: simd_float3x3) -> Bool {
        let volume = simd_length(m.columns.0) * simd_length(m.columns.1) * simd_length(m.columns.2)
        return abs(simd_determinant(m)) > 1e-7 * volume
    }

    static func cofactor(_ m: simd_float3x3) -> simd_float3x3 {
        let largest = max(simd_length(m.columns.0), simd_length(m.columns.1), simd_length(m.columns.2))
        guard largest > 0 else { return m }
        let a = m.columns.0 / largest, b = m.columns.1 / largest, c = m.columns.2 / largest
        return simd_float3x3(simd_cross(b, c), simd_cross(c, a), simd_cross(a, b))
    }

    static func finiteInverse(_ m: GM4) -> GM4? {
        guard isInvertible(linearPart(m)) else { return nil }
        let inv = m.inverse
        return isFinite(inv) ? inv : nil
    }

    static func safeInverse(_ m: GM4) -> GM4 {
        finiteInverse(m) ?? translation(-m.columns.3)
    }

    static func translation(_ offset: GF4) -> GM4 {
        var m = matrix_identity_float4x4
        m.columns.3 = GF4(offset.x, offset.y, offset.z, 1)
        return m
    }

    static func close(_ a: GM4, _ b: GM4) -> Bool {
        var diff: Float = 0
        var mag: Float = 0
        for c in 0 ..< 4 {
            diff = max(diff, simd_reduce_max(simd_abs(a[c] - b[c])))
            mag = max(mag, simd_reduce_max(simd_abs(a[c])))
        }
        return diff <= 1e-4 * (1 + mag)
    }

    static func srgb(_ linear: Float) -> Float {
        let c = min(1, max(0, linear))
        return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    static func triangles(_ indices: [UInt32], mode: Int) -> [UInt32] {
        switch mode {
        case 4:
            let n = indices.count - indices.count % 3
            return n == indices.count ? indices : Array(indices[0 ..< n])
        case 5:
            guard indices.count >= 3 else { return [] }
            var out: [UInt32] = []
            out.reserveCapacity((indices.count - 2) * 3)
            for i in 0 ..< indices.count - 2 {
                if i & 1 == 0 {
                    out.append(indices[i]); out.append(indices[i + 1]); out.append(indices[i + 2])
                } else {
                    out.append(indices[i + 1]); out.append(indices[i]); out.append(indices[i + 2])
                }
            }
            return out
        case 6:
            guard indices.count >= 3 else { return [] }
            var out: [UInt32] = []
            out.reserveCapacity((indices.count - 2) * 3)
            for i in 1 ..< indices.count - 1 {
                out.append(indices[i]); out.append(indices[i + 1]); out.append(indices[0])
            }
            return out
        default:
            return []
        }
    }

    private static func preciseInvertibleCofactor(_ m: simd_float3x3) -> (x: SIMD3<Double>, y: SIMD3<Double>, z: SIMD3<Double>, mirrored: Bool)? {
        let a = SIMD3<Double>(m.columns.0), b = SIMD3<Double>(m.columns.1), c = SIMD3<Double>(m.columns.2)
        let x = simd_cross(b, c), y = simd_cross(c, a), z = simd_cross(a, b)
        let determinant = simd_dot(a, x)
        let volume = simd_length(a) * simd_length(b) * simd_length(c)
        guard abs(determinant) > 1e-7 * volume else { return nil }
        return (x, y, z, determinant < 0)
    }

    static func sameLinearPart(_ a: GM4, _ b: GM4) -> Bool {
        for i in 0 ..< 3 {
            let x = a[i], y = b[i]
            if x.x.bitPattern != y.x.bitPattern || x.y.bitPattern != y.y.bitPattern || x.z.bitPattern != y.z.bitPattern { return false }
        }
        return true
    }

    static func bake(_ m: GM4, positions: inout [Float], normals: inout [Float], indices: inout [UInt32], reuseSurface: Bool = false) {
        var i = 0
        while i + 2 < positions.count {
            let p = m * GF4(positions[i], positions[i + 1], positions[i + 2], 1)
            positions[i] = p.x; positions[i + 1] = p.y; positions[i + 2] = p.z
            i += 3
        }
        if reuseSurface { return }
        let linear = linearPart(m)
        let invertible = isInvertible(linear)
        let normalMatrix = invertible ? linear.inverse.transpose : cofactor(linear)
        let precise = invertible ? nil : preciseInvertibleCofactor(linear)
        let mirrored = precise?.mirrored ?? (invertible && simd_determinant(linear) < 0)
        i = 0
        while i + 2 < normals.count {
            let n = GF3(normals[i], normals[i + 1], normals[i + 2])
            let u: GF3
            if let precise {
                let normal = SIMD3<Double>(n)
                let area = precise.x * normal.x + precise.y * normal.y + precise.z * normal.z
                let length = simd_length(area)
                u = length > 0 && length.isFinite ? GF3(area / (mirrored ? -length : length)) : GF3(0, 1, 0)
            } else {
                let transformed = normalMatrix * n
                let length = simd_length(transformed)
                u = length > 1e-8 && length.isFinite ? transformed / length : GF3(0, 1, 0)
            }
            normals[i] = u.x; normals[i + 1] = u.y; normals[i + 2] = u.z
            i += 3
        }
        if mirrored {
            var t = 0
            while t + 2 < indices.count {
                indices.swapAt(t + 1, t + 2)
                t += 3
            }
        }
    }
}
