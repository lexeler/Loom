import Foundation
import LoomSIMD

extension SceneLight3D {
    private static let codes = 16_384
    private static let encoded: [UInt8] = (0...codes).map { UInt8((SceneSprite3D.encoded(pow(Float($0) / Float(codes), 2)) * 255).rounded()) }

    static func color(_ bytes: SIMD4<UInt8>) -> F4 {
        let decoded = RasterSpriteBrush3D.decoded
        return F4(decoded[Int(bytes.x)], decoded[Int(bytes.y)], decoded[Int(bytes.z)], Float(bytes.w) / 255)
    }

    static func bytes(_ color: F4) -> SIMD4<UInt8> {
        var shown = F4.zero.replacing(with: color, where: color .> 0)
        shown.replace(with: 1, where: shown .> 1)
        let place = shown.squareRoot() * Float(codes) + 0.5
        return SIMD4(encoded[Int(place.x)], encoded[Int(place.y)], encoded[Int(place.z)], 255)
    }
}

struct RasterGloss3D {
    struct Map {
        var sampler: RasterSampler3D
        var transform: F4

        @inline(__always)
        func sample(_ uv: SIMD2<Float>, across: SIMD2<Float>, down: SIMD2<Float>) -> F4 {
            let scale = SIMD2(transform.x, transform.y)
            return sampler.sample(uv * scale + SIMD2(transform.z, transform.w), across: across * scale, down: down * scale)
        }
    }

    private static let smoothest: Float = 0.089

    var texture: Map?
    var glow: Map?
    var emission: Float
    var metalness: Float
    var spread: Float
    var coat: Float
    var coatSpread: Float
    var fill: Float
    var isLit: Bool

    var isPlain: Bool { !isLit && texture == nil && glow == nil }
    var isReduced: Bool { texture?.sampler.isReduced == true || glow?.sampler.isReduced == true }

    init(_ gloss: Gloss3D, texture: RasterSampler3D?, glow: RasterSampler3D?, time: Double) {
        self.texture = texture.map { Map(sampler: $0, transform: gloss.texture.transform(at: time)) }
        self.glow = glow.map { Map(sampler: $0, transform: gloss.emissive.transform(at: time)) }
        let rough = max(gloss.roughness, Self.smoothest), smooth = max(gloss.coatRoughness, Self.smoothest)
        (emission, metalness, fill, isLit) = (gloss.emission, gloss.metalness, gloss.fill, gloss.lit)
        (coat, spread, coatSpread) = (gloss.clearcoat, rough * rough, smooth * smooth)
    }

    func glowing(_ uv: SIMD2<Float>, across: SIMD2<Float>, down: SIMD2<Float>) -> F4 {
        guard let glow else { return .zero }
        let texel = glow.sample(uv, across: across, down: down), straight = texel / max(texel.w, 1e-4)
        let color = F4(SceneLight3D.linear(straight.x), SceneLight3D.linear(straight.y), SceneLight3D.linear(straight.z), 0)
        return color * (texel.w * emission)
    }
}

struct RasterGlossScene3D {
    private struct Lobes {
        var diffuse = F4.zero
        var specular = F4.zero
    }

    var eye = F4.zero
    var ambient = F4.zero
    var towardsSun = F4.zero
    var sun = F4.zero
    var points: [(place: F4, range: Float, color: F4)] = []
    var surfaces: [RasterGloss3D] = []
    let sprites: [String: SceneSprite3D]
    let time: Double

    init(_ lights: SceneLights3D, eye: F3, sprites: [String: SceneSprite3D], time: Double) {
        (self.eye, self.sprites, self.time) = (F4(eye, 0), sprites, time)
        ambient = F4(lights.ambient, 0)
        towardsSun = F4(-lights.direction, 0)
        sun = F4(lights.sun, 0)
        points = lights.points.map { (F4($0.place.x, $0.place.y, $0.place.z, 0), $0.place.w, F4($0.color, 0)) }
    }

    func color(_ surface: RasterGloss3D, albedo: F4, emission: F4, world: F4, normal: F4) -> F4 {
        guard surface.isLit else { return albedo + emission }
        let towardsEye = RasterLight3D.unit(eye - world), plastic = F4(repeating: RasterLight3D.plasticReflectance)
        let mirror = plastic + (albedo - plastic) * surface.metalness, facing = RasterLight3D.dot(normal, towardsEye)
        var lobes = Lobes()
        if sun != .zero { Self.light(&lobes, surface, towardsSun, sun, normal, towardsEye, mirror, max(facing, 1e-4)) }
        for point in points {
            let offset = point.place - world, squared = max(RasterLight3D.dot(offset, offset), 1e-4), share = squared / (point.range * point.range)
            guard share < 1 else { continue }
            let window = 1 - share * share
            Self.light(&lobes, surface, offset / squared.squareRoot(), point.color * (window * window / squared), normal, towardsEye, mirror, max(facing, 1e-4))
        }
        let matte = albedo * (1 - surface.metalness)
        var color = matte * lobes.diffuse + lobes.specular + albedo * ambient + emission
        if surface.fill > 0 {
            let rough = surface.spread
            let bounced = matte * (F4(repeating: 1 - 0.2772 * rough) + matte * (0.3631 * rough))
            color += bounced * (surface.fill * (1 - (1 - 1.1 * rough) * Self.graze(min(max(facing, 0), 1))))
        }
        return color
    }

    @inline(__always)
    private static func graze(_ facing: Float) -> Float {
        let part = 1 - facing, squared = part * part
        return squared * squared * part
    }

    @inline(__always)
    private static func peak(_ facing: Float, _ spread: Float) -> Float {
        let squared = spread * spread, part = facing * facing * (squared - 1) + 1
        return squared / (part * part)
    }

    @inline(__always)
    private static func light(_ lobes: inout Lobes, _ surface: RasterGloss3D, _ towards: F4, _ power: F4, _ normal: F4, _ towardsEye: F4, _ mirror: F4, _ eyed: Float) {
        let lit = RasterLight3D.dot(normal, towards)
        guard lit > 0 else { return }
        let half = RasterLight3D.unit(towards + towardsEye)
        let tilt = min(max(RasterLight3D.dot(normal, half), 0), 1), turn = min(max(RasterLight3D.dot(towards, half), 0), 1)
        let squared = surface.spread * surface.spread, fresnel = graze(turn)
        let shade = 0.5 / (lit * (eyed * eyed * (1 - squared) + squared).squareRoot() + eyed * (lit * lit * (1 - squared) + squared).squareRoot())
        var reflected = (mirror + (F4(repeating: 1) - mirror) * fresnel) * (peak(tilt, surface.spread) * shade)
        if surface.coat > 0 {
            let layer = (0.04 + 0.96 * fresnel) * surface.coat, left = 1 - layer
            reflected = reflected * (left * left) + F4(repeating: layer * peak(tilt, surface.coatSpread) * 0.25 / max(turn * turn, 1e-4))
        }
        lobes.diffuse += power * lit
        lobes.specular += power * lit * reflected
    }
}

struct RasterGlossBrush3D {
    private var id: UInt32 = 0
    private var paint: SIMD4<UInt8>?
    private var turned: Float = 1
    private var left: Float = 0, top: Float = 0
    private var weight = F4.zero, weightX = F4.zero, weightY = F4.zero
    private var world = (F4.zero, F4.zero, F4.zero)
    private var normal = (F4.zero, F4.zero, F4.zero)
    private var tint = (F4.zero, F4.zero, F4.zero)
    private var uv = (SIMD2<Float>.zero, SIMD2<Float>.zero, SIMD2<Float>.zero)
    private var uvX = SIMD2<Float>.zero, uvY = SIMD2<Float>.zero
    private var surface: RasterGloss3D?

    init(clear: SIMD4<UInt8>) { paint = clear }

    private mutating func load(_ frame: RasterFrame3D, _ gloss: RasterGlossScene3D, _ next: UInt32) {
        id = next
        guard next > 0 else { return paint = frame.clear }
        let t = frame.triangles[Int(next) - 1]
        paint = t.isEven ? SceneLight3D.bytes(t.even) : nil
        guard !t.isEven else { return }
        let a = frame.vertices[Int(t.a)], b = frame.vertices[Int(t.b)], c = frame.vertices[Int(t.c)]
        (turned, left, top) = (t.turned ? -1 : 1, Float(t.minX), Float(t.minY))
        (weight, weightX, weightY) = (F4(t.weight, 0), F4(t.weightX, 0), F4(t.weightY, 0))
        world = (F4(a.world, 0), F4(b.world, 0), F4(c.world, 0))
        normal = (F4(a.normal, 0), F4(b.normal, 0), F4(c.normal, 0))
        (tint, uv) = ((a.color, b.color, c.color), (a.uv, b.uv, c.uv))
        uvX = a.uv * t.weightX.x + b.uv * t.weightX.y + c.uv * t.weightX.z
        uvY = a.uv * t.weightY.x + b.uv * t.weightY.y + c.uv * t.weightY.z
        surface = gloss.surfaces[Int(t.surface)]
    }

    @inline(__always)
    private func mixed(_ parts: (F4, F4, F4), _ share: F4) -> F4 { parts.0 * share.x + parts.1 * share.y + parts.2 * share.z }

    mutating func color(_ frame: RasterFrame3D, _ gloss: RasterGlossScene3D, _ next: UInt32, x: Int, y: Int) -> SIMD4<UInt8> {
        if next != id { load(frame, gloss, next) }
        return paint ?? shaded(gloss, Float(x) - left, Float(y) - top)
    }

    private func shaded(_ gloss: RasterGlossScene3D, _ x: Float, _ y: Float) -> SIMD4<UInt8> {
        guard let surface else { return .zero }
        var share = weight + weightX * x + weightY * y
        let sum = share.x + share.y + share.z
        share = sum > 0 ? share / sum : F4(repeating: 1 / 3)
        var albedo = mixed(tint, share), emission = F4.zero
        if surface.texture != nil || surface.glow != nil {
            let at = uv.0 * share.x + uv.1 * share.y + uv.2 * share.z
            var across = SIMD2<Float>.zero, down = SIMD2<Float>.zero
            if surface.isReduced, sum > 0 {
                across = (uvX - at * (weightX.x + weightX.y + weightX.z)) / sum
                down = (uvY - at * (weightY.x + weightY.y + weightY.z)) / sum
            }
            if let texture = surface.texture { albedo *= texture.sample(at, across: across, down: down) }
            emission = surface.glowing(at, across: across, down: down)
        }
        let facing = RasterLight3D.unit(mixed(normal, share)) * turned
        return SceneLight3D.bytes(gloss.color(surface, albedo: albedo, emission: emission, world: mixed(world, share), normal: facing))
    }
}

extension RasterLane3D {
    static func shade(_ frame: RasterFrame3D, _ gloss: RasterGlossScene3D, _ columns: Range<Int>, top: Int, bottom: Int, _ owner: [SIMD4<UInt32>], _ pixels: inout [UInt8], _ start: Int) {
        var brush = RasterGlossBrush3D(clear: frame.clear)
        for y in top..<bottom {
            let row = (y - top) * frame.width
            for x in columns {
                let ids = owner[row + x]
                var color = brush.color(frame, gloss, ids.x, x: x, y: y)
                if ids != SIMD4(repeating: ids.x) {
                    let second = ids.y == ids.x ? color : brush.color(frame, gloss, ids.y, x: x, y: y)
                    let third = ids.z == ids.y ? second : brush.color(frame, gloss, ids.z, x: x, y: y)
                    let fourth = ids.w == ids.z ? third : brush.color(frame, gloss, ids.w, x: x, y: y)
                    color = RasterSpriteBrush3D.resolveLinear(color, second, third, fourth)
                }
                put(color, &pixels, start + (row + x) * 4)
            }
        }
    }

    static func fill(_ frame: RasterFrame3D, _ gloss: RasterGlossScene3D, _ columns: Range<Int>, top: Int, bottom: Int, _ owner: [SIMD4<UInt32>], _ samples: inout [SIMD4<UInt32>]) {
        var brush = RasterGlossBrush3D(clear: frame.clear)
        for y in top..<bottom {
            for x in columns {
                let i = (y - top) * frame.width + x, ids = owner[i]
                var last = packed(brush.color(frame, gloss, ids.x, x: x, y: y)), colors = SIMD4(repeating: last)
                for s in 1..<4 {
                    if ids[s] != ids[s - 1] { last = packed(brush.color(frame, gloss, ids[s], x: x, y: y)) }
                    colors[s] = last
                }
                samples[i] = colors
            }
        }
    }
}
