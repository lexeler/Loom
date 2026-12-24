import LoomSIMD

struct RasterBlend3D {
    static let maxLayers: Float = 16

    let indices: ArraySlice<UInt32>
    let base: Int
    let surface: RasterSurface3D
    let distance: Float
}

struct RasterOpacity3D {
    private let own: F3
    private let u: F3
    private let v: F3
    private let texture: RasterTexture3D?
    private let surface: RasterSurface3D

    init(_ frame: RasterFrame3D, _ a: Int, _ b: Int, _ c: Int, _ surface: RasterSurface3D) {
        let (a, b, c) = (frame.vertices[a], frame.vertices[b], frame.vertices[c])
        own = F3(a.color.w, b.color.w, c.color.w)
        u = F3(a.uv.x, b.uv.x, c.uv.x)
        v = F3(a.uv.y, b.uv.y, c.uv.y)
        texture = surface.texture < 0 ? nil : frame.textures[surface.texture]
        self.surface = surface
    }

    @inline(__always)
    func value(_ weight: F3) -> Float {
        let sum = weight.sum(), share = sum > 0 ? weight / sum : F3(repeating: 1 / 3), level = min(1, (own * share).sum())
        guard let texture else { return level }
        return level * texture.sample(SIMD2((u * share).sum(), (v * share).sum()), surface.wrap).w
    }

    @inline(__always)
    func covers(_ weight: F3) -> Bool { value(weight) >= surface.cutoff }
}

extension RasterFrame3D {
    mutating func addBlended() {
        guard !blended.isEmpty else { return }
        firstBlend = UInt32(triangles.count)
        var available = Float(width * height) * RasterBlend3D.maxLayers
        let nearest = blended.enumerated().sorted { ($0.element.distance, $1.offset) < ($1.element.distance, $0.offset) }.map(\.element)
        let kept = nearest.filter { draw in
            available -= area(draw)
            return available >= 0
        }
        for draw in kept.reversed() {
            var surface = draw.surface
            if !surface.culls {
                surface.side = .back
                add(draw.indices, base: draw.base, surface)
                surface.side = .front
            }
            add(draw.indices, base: draw.base, surface)
        }
    }

    private func area(_ draw: RasterBlend3D) -> Float {
        let whole = Float(width * height)
        var sum: Float = 0, i = draw.indices.startIndex
        while i + 2 < draw.indices.endIndex, sum <= whole * RasterBlend3D.maxLayers {
            let corners = (draw.base + Int(draw.indices[i]), draw.base + Int(draw.indices[i + 1]), draw.base + Int(draw.indices[i + 2]))
            i += 3
            guard max(corners.0, corners.1, corners.2) < vertices.count else { continue }
            let (a, b, c) = (vertices[corners.0], vertices[corners.1], vertices[corners.2]), any = a.code | b.code | c.code
            if any & RasterVertex3D.invalid != 0 || a.code & b.code & c.code & RasterVertex3D.outside != 0 { continue }
            guard any & (RasterVertex3D.near | RasterVertex3D.wide) == 0 else {
                sum += whole
                continue
            }
            let (p, q) = (b.screen - a.screen, c.screen - a.screen), size = p.x * q.y - p.y * q.x
            if size < 0 || !draw.surface.culls { sum += min(whole, abs(size) / 2) }
        }
        return sum
    }
}
