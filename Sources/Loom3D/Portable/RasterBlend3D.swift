import LoomModelPayload
import LoomSIMD

struct RasterFinish3D {
    static let solid: Float = 0.999

    var cutoff: Float = -1
    var blends = false
    var hasSolid = false
    var wrap = ModelPreviewPayload.Wrap()
    var emission = F4.zero
    var emissionTexture = -1
    var emissionWrap = ModelPreviewPayload.Wrap()
    var readsAlpha: Bool { blends || cutoff >= 0 }
}

struct RasterBlend3D {
    static let maxLayers: Float = 16

    let indices: ArraySlice<UInt32>
    let base: Int
    let surface: RasterSurface3D
    let opacity: Float
    let distance: Float

    init(_ frame: RasterFrame3D, _ indices: ArraySlice<UInt32>, base: Int, _ surface: RasterSurface3D, opacity: Float, eye: F3) {
        (self.indices, self.base, self.surface, self.opacity) = (indices, base, surface, opacity)
        var lo = F3(repeating: .greatestFiniteMagnitude), hi = -lo
        for index in indices where base + Int(index) < frame.vertices.count {
            let v = frame.vertices[base + Int(index)]
            guard v.code & RasterVertex3D.invalid == 0 else { continue }
            (lo, hi) = (simd_min(lo, v.world), simd_max(hi, v.world))
        }
        let offset = (lo + hi) / 2 - eye
        distance = (offset * offset).sum()
    }

    func sorted(_ frame: RasterFrame3D) -> [UInt32] {
        var keys: [UInt64] = []
        keys.reserveCapacity(indices.count / 3)
        for triangle in 0..<indices.count / 3 {
            let at = indices.startIndex + triangle * 3, corners = (base + Int(indices[at]), base + Int(indices[at + 1]), base + Int(indices[at + 2]))
            guard max(corners.0, corners.1, corners.2) < frame.vertices.count else { continue }
            let a = frame.vertices[corners.0], b = frame.vertices[corners.1], c = frame.vertices[corners.2], any = a.code | b.code | c.code
            if any & RasterVertex3D.invalid != 0 || a.code & b.code & c.code & RasterVertex3D.outside != 0 { continue }
            if surface.culls, any & (RasterVertex3D.near | RasterVertex3D.wide) == 0 {
                let p = b.screen - a.screen, q = c.screen - a.screen
                if p.x * q.y - p.y * q.x > 0 { continue }
            }
            let depth = a.clip.z + b.clip.z + c.clip.z, bits = (depth.isFinite ? depth : 0).bitPattern
            keys.append(UInt64(bits >> 31 == 1 ? bits : ~bits & 0x7FFF_FFFF) << 32 | UInt64(triangle))
        }
        keys.sort()
        var made: [UInt32] = []
        made.reserveCapacity(keys.count * 3)
        for key in keys {
            let at = indices.startIndex + Int(key & 0xFFFF_FFFF) * 3
            made.append(indices[at])
            made.append(indices[at + 1])
            made.append(indices[at + 2])
        }
        return made
    }
}

struct RasterOpacity3D {
    private let own: F3
    private let u: F3
    private let v: F3
    private let texture: RasterTexture3D?
    private let wrap: ModelPreviewPayload.Wrap
    private let cutoff: Float

    init?(_ frame: RasterFrame3D, _ a: Int, _ b: Int, _ c: Int, _ surface: RasterSurface3D) {
        guard surface.finish >= 0 else { return nil }
        let finish = frame.finishes[surface.finish]
        guard finish.readsAlpha else { return nil }
        let (a, b, c) = (frame.vertices[a], frame.vertices[b], frame.vertices[c])
        own = F3(a.color.w, b.color.w, c.color.w)
        u = F3(a.uv.x, b.uv.x, c.uv.x)
        v = F3(a.uv.y, b.uv.y, c.uv.y)
        texture = surface.texture < 0 ? nil : frame.textures[surface.texture]
        (wrap, cutoff) = (finish.wrap, finish.cutoff - 0.001)
    }

    @inline(__always)
    func value(_ weight: F3) -> Float {
        let sum = weight.sum(), share = sum > 0 ? weight / sum : F3(repeating: 1 / 3), level = min(1, (own * share).sum())
        guard let texture else { return level }
        return level * texture.sample(SIMD2((u * share).sum(), (v * share).sum()), wrap).w
    }

    @inline(__always)
    func covers(_ weight: F3) -> Bool { value(weight) >= cutoff }
}

extension RasterFrame3D {
    mutating func addBlended() {
        guard !blended.isEmpty else { return }
        var available = Float(width * height) * RasterBlend3D.maxLayers
        let nearest = blended.enumerated().sorted { ($0.element.distance, $1.offset) < ($1.element.distance, $0.offset) }.map(\.element)
        let kept = nearest.prefix { draw in
            available -= visibleArea(draw, limit: available)
            return available >= 0
        }
        for draw in nearest[kept.endIndex...] {
            var surface = draw.surface, finish = finishes[surface.finish]
            finish.blends = false
            finish.cutoff = surface.texture >= 0 ? 0.5 * draw.opacity : 0
            surface.finish = finishes.count
            finishes.append(finish)
            add(draw.indices, base: draw.base, surface)
        }
        firstBlend = UInt32(triangles.count)
        for draw in kept.reversed() {
            let indices = draw.sorted(self)
            var surface = draw.surface
            if !surface.culls {
                surface.side = .back
                add(indices[...], base: draw.base, surface)
                surface.side = .front
            }
            add(indices[...], base: draw.base, surface)
        }
    }

    private func visibleArea(_ draw: RasterBlend3D, limit: Float) -> Float {
        var sum: Float = 0, i = draw.indices.startIndex
        while i + 2 < draw.indices.endIndex, sum <= limit {
            let corners = (draw.base + Int(draw.indices[i]), draw.base + Int(draw.indices[i + 1]), draw.base + Int(draw.indices[i + 2]))
            i += 3
            guard max(corners.0, corners.1, corners.2) < vertices.count else { continue }
            let (a, b, c) = (vertices[corners.0], vertices[corners.1], vertices[corners.2]), any = a.code | b.code | c.code
            if any & RasterVertex3D.invalid != 0 || a.code & b.code & c.code & RasterVertex3D.outside != 0 { continue }
            var area: Float
            if any & (RasterVertex3D.outside | RasterVertex3D.wide) == 0 {
                let p = b.screen - a.screen, q = c.screen - a.screen
                area = (p.x * q.y - p.y * q.x) / 2
            } else {
                area = clippedArea([a.clip, b.clip, c.clip])
            }
            if draw.surface.culls { area = min(0, area) }
            sum += abs(area)
        }
        return sum
    }

    private func clippedArea(_ corners: [F4]) -> Float {
        func reach(_ v: F4, _ plane: Int) -> Float {
            switch plane {
            case 0: return v.z
            case 1: return v.w - v.x
            case 2: return v.w + v.x
            case 3: return v.w - v.y
            default: return v.w + v.y
            }
        }
        var polygon = corners
        for plane in 0..<5 {
            var kept: [F4] = []
            for i in polygon.indices {
                let v = polygon[i], next = polygon[(i + 1) % polygon.count], here = reach(v, plane), there = reach(next, plane)
                if here >= 0 { kept.append(v) }
                if here >= 0 && there < 0 || here < 0 && there >= 0 { kept.append(v + (next - v) * (here / (here - there))) }
            }
            polygon = kept
            guard polygon.count >= 3 else { return 0 }
        }
        let points = polygon.map { SIMD2(($0.x / $0.w + 1) * half.x, (1 - $0.y / $0.w) * half.y) }
        var sum: Float = 0
        for i in points.indices {
            let p = points[i], q = points[(i + 1) % points.count]
            sum += p.x * q.y - p.y * q.x
        }
        return sum.isFinite ? sum / 2 : 0
    }
}
