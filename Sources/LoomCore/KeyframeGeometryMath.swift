import LoomCoreAnimation
import Foundation

package struct LoomPlanarMatrix: Equatable {
    package var m11: Double
    package var m12: Double
    package var m14: Double
    package var m21: Double
    package var m22: Double
    package var m24: Double
    package var m41: Double
    package var m42: Double
    package var m44: Double

    package init(m11: Double, m12: Double, m14: Double, m21: Double, m22: Double, m24: Double, m41: Double, m42: Double, m44: Double) {
        self.m11 = m11
        self.m12 = m12
        self.m14 = m14
        self.m21 = m21
        self.m22 = m22
        self.m24 = m24
        self.m41 = m41
        self.m42 = m42
        self.m44 = m44
    }

    package static let identity = LoomPlanarMatrix(
        m11: 1, m12: 0, m14: 0,
        m21: 0, m22: 1, m24: 0,
        m41: 0, m42: 0, m44: 1
    )
}

public enum LoomKeyframeGeometryMath {
    package static let maxVertices = LoomKeyframeMaskPolicy.vertices

    package static func foldsOffset(_ k: LoomKeyframes, _ track: String) -> Bool {
        guard track == "x" || track == "y", let frames = k.lists["matrix"] else { return false }
        return k.values[track]?.count == frames.count
    }

    public static func maskRects(_ k: LoomKeyframes) -> [CGRect]? {
        guard let frames = k.lists["maskRect"], frames.count >= 2 else { return nil }
        return frames.map { frame in
            let n = (frame.asList ?? []).map { CGFloat($0.asDouble ?? 0) }
            guard n.count == 4 else { return .zero }
            return CGRect(x: n[0], y: n[1], width: n[2], height: n[3]).standardized
        }
    }

    package static func paddedVertices(_ points: [CGPoint], origin: CGPoint, limit: Int = maxVertices) -> [CGPoint] {
        var padded = points.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }
        if padded.isEmpty { padded = [.zero] }
        while padded.count < limit { padded.append(padded[padded.count - 1]) }
        return Array(padded.prefix(limit))
    }

    package static func polygon(_ rect: CGRect, bounds: CGRect, anchor a: CGPoint, matrix t: LoomPlanarMatrix) -> [CGPoint] {
        let shift = CGPoint(x: a.x - bounds.minX, y: a.y - bounds.minY)
        func forward(_ q: CGPoint) -> CGPoint? {
            let x = Double(q.x - a.x), y = Double(q.y - a.y)
            let w = x * t.m14 + y * t.m24 + t.m44
            guard w > 1e-6 else { return nil }
            return CGPoint(
                x: shift.x + CGFloat((x * t.m11 + y * t.m21 + t.m41) / w),
                y: shift.y + CGFloat((x * t.m12 + y * t.m22 + t.m42) / w)
            )
        }
        let m00 = t.m11, m01 = t.m12, m02 = t.m14
        let m10 = t.m21, m11 = t.m22, m12 = t.m24
        let m20 = t.m41, m21 = t.m42, m22 = t.m44
        let c00 = m11 * m22 - m12 * m21
        let c01 = m12 * m20 - m10 * m22
        let c02 = m10 * m21 - m11 * m20
        let det = m00 * c00 + m01 * c01 + m02 * c02
        guard abs(det) > 1e-12 else { return [] }
        let i00 = c00 / det
        let i01 = (m02 * m21 - m01 * m22) / det
        let i02 = (m01 * m12 - m02 * m11) / det
        let i10 = c01 / det
        let i11 = (m00 * m22 - m02 * m20) / det
        let i12 = (m02 * m10 - m00 * m12) / det
        let i20 = c02 / det
        let i21 = (m01 * m20 - m00 * m21) / det
        let i22 = (m00 * m11 - m01 * m10) / det
        func backward(_ p: CGPoint) -> CGPoint {
            let x = Double(p.x - shift.x), y = Double(p.y - shift.y)
            let X = x * i00 + y * i10 + i20
            let Y = x * i01 + y * i11 + i21
            let W = x * i02 + y * i12 + i22
            guard abs(W) > 1e-9 else { return a }
            return CGPoint(x: a.x + CGFloat(X / W), y: a.y + CGFloat(Y / W))
        }
        var quad: [CGPoint] = []
        for grow in [max(bounds.width, bounds.height), 0] {
            let b = bounds.insetBy(dx: -grow, dy: -grow)
            let corners = [
                CGPoint(x: b.minX, y: b.minY),
                CGPoint(x: b.maxX, y: b.minY),
                CGPoint(x: b.maxX, y: b.maxY),
                CGPoint(x: b.minX, y: b.maxY)
            ].compactMap(forward)
            if corners.count == 4 {
                quad = corners
                break
            }
        }
        guard !quad.isEmpty else { return [] }
        return clip(quad, to: rect).map(backward)
    }

    package static func clip(_ polygon: [CGPoint], to r: CGRect) -> [CGPoint] {
        var out = polygon
        let edges: [(CGPoint) -> CGFloat] = [
            { $0.x - r.minX },
            { r.maxX - $0.x },
            { $0.y - r.minY },
            { r.maxY - $0.y }
        ]
        for inside in edges {
            guard !out.isEmpty else { break }
            let input = out
            out = []
            for (index, current) in input.enumerated() {
                let previous = input[(index + input.count - 1) % input.count]
                let dc = inside(current), dp = inside(previous)
                if dc >= 0 {
                    if dp < 0 { out.append(cross(previous, current, dp, dc)) }
                    out.append(current)
                } else if dp >= 0 {
                    out.append(cross(previous, current, dp, dc))
                }
            }
        }
        return out
    }

    private static func cross(_ a: CGPoint, _ b: CGPoint, _ da: CGFloat, _ db: CGFloat) -> CGPoint {
        let f = da / (da - db)
        return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
    }

    package static func conjugated(_ m: LoomPlanarMatrix, pivot: CGPoint, scaleX: CGFloat, scaleY: CGFloat) -> LoomPlanarMatrix {
        let sx = Double(scaleX == 0 ? 1 : scaleX)
        let sy = Double(scaleY == 0 ? 1 : scaleY)
        let px = Double(pivot.x)
        let py = Double(pivot.y)
        let s11 = m.m11
        let s12 = m.m12 * (sy / sx)
        let s14 = m.m14 / sx
        let s21 = m.m21 * (sx / sy)
        let s22 = m.m22
        let s24 = m.m24 / sy
        let s41 = m.m41 * sx
        let s42 = m.m42 * sy
        let s44 = m.m44
        let l41 = s41 - px * s11 - py * s21
        let l42 = s42 - px * s12 - py * s22
        let l44 = s44 - px * s14 - py * s24
        return LoomPlanarMatrix(
            m11: s11 + s14 * px,
            m12: s12 + s14 * py,
            m14: s14,
            m21: s21 + s24 * px,
            m22: s22 + s24 * py,
            m24: s24,
            m41: l41 + l44 * px,
            m42: l42 + l44 * py,
            m44: l44
        )
    }
}
