import Foundation
import LoomSIMD

struct RasterWater3D {
    static let dash = Int(UInt8(ascii: "-")), doubleDash = Int(UInt8(ascii: "="))
    private static let cycle = Float(2 * Double.pi / ScenePhases3D.clockWrap)
    private var time: Float = 0
    private(set) var drift = SIMD2<Float>.zero
    private var ripples: [SIMD2<Float>] = []
    private var rain: Float = 0

    var bytes: Int { ripples.capacity * MemoryLayout<SIMD2<Float>>.stride }

    mutating func update(_ scene: Scene3DModel) {
        ripples.removeAll(keepingCapacity: true)
        rain = 0
        guard scene.hasWater else { return }
        time = Float(scene.time.truncatingRemainder(dividingBy: ScenePhases3D.clockWrap))
        drift.x = Float(scene.time * 0.12)
        for id in scene.rippleIds {
            guard let n = scene.node(id), n.shown else { continue }
            let p = n.worldPosition
            ripples.append(SIMD2(p.x, p.z))
        }
        for n in scene.particleNodes where n.shown { rain = max(rain, n.particles?.rings ?? 0) }
    }

    private static func length(_ d: SIMD2<Float>) -> Float {
        (d.x * d.x + d.y * d.y).squareRoot()
    }

    private func drop(_ p: SIMD2<Float>) -> Float {
        let cell = (p / 0.7).rounded(.down)
        guard let x = Int32(exactly: cell.x), let y = Int32(exactly: cell.y) else { return 0 }
        let h = RasterGlyphs3D.hash(UInt32(bitPattern: x) &+ 9001, UInt32(bitPattern: y) &+ 77)
        guard Float((h >> 8) & 255) / 255 < rain else { return 0 }
        let phase = time * (5325 / Float(ScenePhases3D.clockWrap)) + Float(h & 65535) / 65535
        let life = phase - floor(phase)
        let offset = SIMD2(Float((h >> 16) & 255), Float(h >> 24)) / 510
        let gap = abs(Self.length(p - (cell + 0.25 + offset) * 0.7) - life * 0.3)
        return max(0, 1 - gap / 0.025) * (1 - life)
    }

    func waves(_ p: SIMD2<Float>, _ ink: Float, _ shadow: Float) -> Float {
        let phase = time * Self.cycle
        let wave = sin(p.y * 14 + sin(p.x * 3 + phase * 652) * 1.2 + phase * 717)
        let glint = pow(max(0, wave), 28) * 0.5 * shadow
        let marks: Float = sin(p.y * 3 + p.x * 0.9 + phase * 196) >= 0.65 ? 0.25 * ink : 0
        var rings: Float = 0
        for ripple in ripples {
            let distance = Self.length(p - ripple)
            let crest = sin(distance * 20 - phase * 2282)
            if crest > 0 { rings += pow(crest, 22) * exp(-distance * 0.65) }
        }
        if rain > 0 { rings += drop(p) }
        return marks + glint + min(1, rings) * 0.9
    }

    private static func streak(_ r: F4, _ l: F4, _ jitter: Float) -> Float {
        let rr = r.x * r.x + r.z * r.z, ll = l.x * l.x + l.z * l.z
        guard rr > 1e-6, ll > 1e-6 else { return 0 }
        let lateral = 1 - (r.x * l.x + r.z * l.z) / (rr * ll).squareRoot()
        let vertical = r.y - l.y + jitter
        return exp(-lateral / 0.0012 - vertical * vertical / 0.05)
    }

    static func reflection(_ centre: F4, _ hash: UInt32, _ light: RasterLight3D, _ shadow: Float) -> F4 {
        let v = RasterLight3D.unit(light.eye - centre)
        let r = F4(-v.x, v.y, -v.z, 0), jitter = (Float(hash >> 24) / 255 - 0.5) * 0.06
        var glow = light.sun * (streak(r, light.towardsSun, jitter) * shadow)
        for point in light.points {
            let d = point.position - centre
            let distance = RasterLight3D.dot(d, d).squareRoot()
            let falloff = 1 - distance / (point.range * 2.5)
            if falloff > 0 { glow += point.color * (streak(r, d / max(distance, 1e-4), jitter) * falloff) }
        }
        return glow
    }
}

extension RasterGlyphTriangle3D {
    @inline(never)
    func water(_ base: RasterQuad3D, _ t: RasterTriangle3D, _ sum: F4, world: RasterQuad3D, light: RasterLight3D,
               seen: SIMDMask<SIMD4<Int32>>) -> RasterQuad3D {
        var colors = RasterQuad3D(F4.zero)
        for i in 0..<4 where seen[i] {
            let inverse: Float = sum[i] > 0 ? 1 / sum[i] : 0
            let color = water(F4(base[i], 0), F4(world[i], 0), t.weightX * inverse, t.weightY * inverse, light)
            (colors.x[i], colors.y[i], colors.z[i]) = (color.x, color.y, color.z)
        }
        return colors
    }

    func water(_ base: F4, _ world: F4, _ dx: F3, _ dy: F3, _ light: RasterLight3D) -> F4 {
        let position = F3(world.x, world.y, world.z)
        let shadow = light.shadow?.visibility(position, F3(0, 1, 0)) ?? 1
        let keep = light.shadows.ambient + (1 - light.shadows.ambient) * shadow
        let view = RasterLight3D.unit(light.eye - world)
        let fresnel = pow(1 - max(0, min(1, view.y)), 4)
        let lit: F4 = base * (light.ambient * 0.5 + 0.08), sky: F4 = light.fogColor * (fresnel * 0.3)
        var color = (lit + sky) * keep
        let cloud = light.clouds?.sunlight(at: world) ?? 1
        color *= 1 - 0.3 * (1 - cloud)
        let p = SIMD2(world.x, world.z), size = SIMD2(g.cellFillGrain.x, g.cellFillGrain.y)
        let grid = (p + atlas.water.drift) / size, cell = grid.rounded(.down)
        guard let x = Int32(exactly: cell.x), let y = Int32(exactly: cell.y) else { return light.distanceFogged(color, at: world) }
        let hash = RasterGlyphs3D.hash(UInt32(bitPattern: x), UInt32(bitPattern: y))
        let centre = (cell + 0.5) * size - atlas.water.drift
        let glow = RasterWater3D.reflection(F4(centre.x, world.y, centre.y, 0), hash, light, shadow * cloud)
        let level = max(glow.x, glow.y, glow.z)
        func gradient(_ d: F3) -> SIMD2<Float> {
            let v = a.point * d.x + b.point * d.y + c.point * d.z - position * d.sum()
            return SIMD2(v.x, v.z) / size
        }
        let uv = grid - cell, across = gradient(dx), down = gradient(dy)
        if level > 0.18 {
            let code = level > 0.55 ? RasterWater3D.doubleDash : RasterWater3D.dash
            let ink = RasterGlyph3D.ink(atlas.texels, atlas.start(g.maskOffset + code), uv, across, down)
            color += glow * (ink * (level > 0.55 ? 1.4 : 0.8) / level)
        } else {
            var choice = hash
            if g.live.w > 0 {
                var phase = atlas.time * Double(g.live.x) + Double((hash >> 8) & 255) / 255
                if g.live.z > 0 { phase += atlas.gust(world) * Double(g.live.z) }
                if let slot = Int64(exactly: floor(phase)) { choice = Self.pick(hash, UInt32(truncatingIfNeeded: slot)) }
            }
            let ink = RasterGlyph3D.ink(atlas.texels, atlas.picked(material, UInt32(g.countSparseInk.x), choice), uv, across, down)
            if ink > 0 {
                let tint = base * 0.65 + 0.35 + light.sun * 0.15
                color += tint * (ink * atlas.water.waves(p, g.countSparseInk.z, shadow) * keep)
            }
        }
        return light.distanceFogged(color, at: world)
    }
}
