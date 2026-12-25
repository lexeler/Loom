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

    static func bytes(_ color: RasterQuad3D) -> SIMD4<UInt32> {
        let encoded = Self.encoded
        @inline(__always)
        func byte(_ part: F4) -> SIMD4<UInt32> {
            let shown = F4.zero.replacing(with: part.replacing(with: 1, where: part .> 1), where: part .> 0)
            let code: F4 = shown.squareRoot() * Float(codes) + 0.5, place = code.wholeBelow.smallInteger
            return SIMD4(UInt32(encoded[Int(place.x)]), UInt32(encoded[Int(place.y)]), UInt32(encoded[Int(place.z)]), UInt32(encoded[Int(place.w)]))
        }
        return byte(color.x) | byte(color.y) &<< 8 | byte(color.z) &<< 16 | 0xFF00_0000
    }
}

private extension RasterQuad3D {
    @inline(__always)
    func kept(where mask: SIMDMask<SIMD4<Int32>>) -> Self {
        Self(F4.zero.replacing(with: x, where: mask), F4.zero.replacing(with: y, where: mask), F4.zero.replacing(with: z, where: mask))
    }
}

struct RasterGlossFinish3D {
    var metalness: F4
    var spread: F4
    var open = F4(repeating: 1)
}

struct RasterGloss3D {
    struct Map {
        var sampler: RasterSampler3D
        var transform: F4

        func sample(_ at: RasterPoint3D, across: RasterPoint3D, down: RasterPoint3D, seen: SIMDMask<SIMD4<Int32>>) -> RasterSampler3D.Quad {
            let place = RasterPoint3D(at.x * transform.x + transform.z, at.y * transform.y + transform.w)
            return sampler.sample(place, across: RasterPoint3D(across.x * transform.x, across.y * transform.y),
                                  down: RasterPoint3D(down.x * transform.x, down.y * transform.y), seen: seen)
        }
    }

    private static let smoothest: Float = 0.089

    var texture: Map?
    var glow: Map?
    var emission: Float
    var metalness: Float
    var roughness: Float
    var spread: Float
    var coat: Float
    var coatSpread: Float
    var fill: Float
    var isLit: Bool
    var relief: RasterTexture3D?
    var reliefScale: Float = 1
    var finish: RasterTexture3D?

    var hasPictures: Bool { texture != nil || glow != nil }
    var isPlain: Bool { !isLit && !hasPictures }
    var isReduced: Bool { texture?.sampler.isReduced == true || glow?.sampler.isReduced == true }
    var forOneLane: Self {
        var own = self
        if let texture { own.texture = Map(sampler: texture.sampler.forOneLane, transform: texture.transform) }
        if let glow { own.glow = Map(sampler: glow.sampler.forOneLane, transform: glow.transform) }
        return own
    }

    init(_ gloss: Gloss3D, texture: RasterSampler3D?, glow: RasterSampler3D?, time: Double) {
        self.texture = texture.map { Map(sampler: $0, transform: gloss.texture.isEmpty ? GlossMap3D.ownPicture : gloss.texture.transform(at: time)) }
        self.glow = glow.map { Map(sampler: $0, transform: gloss.emissive.transform(at: time)) }
        let rough = max(gloss.roughness, Self.smoothest), smooth = max(gloss.coatRoughness, Self.smoothest)
        (emission, metalness, fill, isLit) = (gloss.emission, gloss.metalness, gloss.fill, gloss.lit)
        roughness = gloss.roughness
        (coat, spread, coatSpread) = (gloss.clearcoat, rough * rough, smooth * smooth)
    }

    var finishing: RasterGlossFinish3D { RasterGlossFinish3D(metalness: F4(repeating: metalness), spread: F4(repeating: spread)) }

    func finishing(_ texel: RasterQuad3D) -> RasterGlossFinish3D {
        let rough: F4 = (texel.y * roughness).atLeast(Self.smoothest)
        return RasterGlossFinish3D(metalness: texel.z * metalness, spread: rough * rough, open: texel.x)
    }

    func glowing(_ at: RasterPoint3D, across: RasterPoint3D, down: RasterPoint3D, seen: SIMDMask<SIMD4<Int32>>) -> RasterQuad3D {
        var light = RasterQuad3D(F4.zero)
        guard let glow else { return light }
        let (color, alpha) = glow.sample(at, across: across, down: down, seen: seen), straight = color / alpha.atLeast(1e-4)
        for i in 0..<4 where alpha[i] > 0 {
            let part = straight[i], red = SceneLight3D.linear(part.x)
            light.x[i] = red
            light.y[i] = part.y == part.x ? red : SceneLight3D.linear(part.y)
            light.z[i] = part.z == part.x ? red : SceneLight3D.linear(part.z)
        }
        return light * (alpha * emission)
    }
}

struct RasterGlossScene3D {
    private struct Lobes {
        var diffuse = RasterQuad3D(F4.zero)
        var specular = RasterQuad3D(F4.zero)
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

    func color(_ surface: RasterGloss3D, _ finish: RasterGlossFinish3D, albedo: RasterQuad3D, emission: RasterQuad3D, world: RasterQuad3D, normal: RasterQuad3D,
               seen: SIMDMask<SIMD4<Int32>>) -> RasterQuad3D {
        guard surface.isLit else { return albedo + emission }
        let towardsEye = (RasterQuad3D(eye) - world).unit, plastic = RasterQuad3D(F4(repeating: RasterLight3D.plasticReflectance))
        let mirror = plastic + (albedo - plastic) * finish.metalness, facing = normal.dot(towardsEye), eyed = facing.atLeast(1e-4)
        var lobes = Lobes()
        if sun != .zero { Self.light(&lobes, surface, finish.spread, RasterQuad3D(towardsSun), RasterQuad3D(sun), normal, towardsEye, mirror, eyed, seen) }
        for point in points {
            let offset = RasterQuad3D(point.place) - world, squared = offset.dot(offset).atLeast(1e-4)
            let share: F4 = squared / (point.range * point.range), isNear = seen .& (share .< 1)
            guard any(isNear) else { continue }
            let window: F4 = 1 - share * share, power: F4 = window * window / squared
            Self.light(&lobes, surface, finish.spread, offset / squared.squareRoot(), RasterQuad3D(point.color) * power, normal, towardsEye, mirror, eyed, isNear)
        }
        let matte = albedo * (1 - finish.metalness), direct = matte * lobes.diffuse + lobes.specular
        var color = direct + albedo * RasterQuad3D(ambient) * finish.open + emission
        if surface.fill > 0 {
            let rough = finish.spread, rim: F4 = 1 - 1.1 * rough, even: F4 = 1 - 0.2772 * rough
            let bounced = matte * (RasterQuad3D(even, even, even) + matte * (0.3631 * rough))
            let level: F4 = 1 - Self.graze(facing.within(1)) * rim
            color = color + bounced * (level * surface.fill * finish.open)
        }
        return color
    }

    @inline(__always)
    private static func graze(_ facing: F4) -> F4 {
        let part: F4 = 1 - facing, squared = part * part
        return squared * squared * part
    }

    @inline(__always)
    private static func peak(_ facing: F4, _ spread: F4) -> F4 {
        let squared = spread * spread, part: F4 = facing * facing * (squared - 1) + 1
        return squared / (part * part)
    }

    @inline(__always)
    private static func light(_ lobes: inout Lobes, _ surface: RasterGloss3D, _ spread: F4, _ towards: RasterQuad3D, _ power: RasterQuad3D, _ normal: RasterQuad3D,
                              _ towardsEye: RasterQuad3D, _ mirror: RasterQuad3D, _ eyed: F4, _ seen: SIMDMask<SIMD4<Int32>>) {
        let lit = normal.dot(towards), isLit = seen .& (lit .> 0)
        guard any(isLit) else { return }
        let half = (towards + towardsEye).unit, tilt = normal.dot(half).within(1), turn = towards.dot(half).within(1)
        let squared: F4 = spread * spread, rest: F4 = 1 - squared, fresnel = graze(turn)
        let away: F4 = (eyed * eyed * rest + squared).squareRoot(), back: F4 = (lit * lit * rest + squared).squareRoot()
        let shade: F4 = 0.5 / (lit * away + eyed * back)
        var reflected = (mirror + (RasterQuad3D(F4(repeating: 1)) - mirror) * fresnel) * (peak(tilt, spread) * shade)
        if surface.coat > 0 {
            let layer: F4 = (0.04 + 0.96 * fresnel) * surface.coat, left: F4 = 1 - layer
            let shine: F4 = layer * peak(tilt, F4(repeating: surface.coatSpread)) * 0.25 / (turn * turn).atLeast(1e-4)
            reflected = reflected * (left * left) + RasterQuad3D(shine, shine, shine)
        }
        let given = power * lit
        lobes.diffuse = lobes.diffuse + given.kept(where: isLit)
        lobes.specular = lobes.specular + (given * reflected).kept(where: isLit)
    }
}

struct RasterGlossBrush3D {
    private var id: UInt32 = 0
    private var paint: UInt32?
    private var from = 0
    private var colors = SIMD4<UInt32>.zero
    private var turned: Float = 1
    private var left = 0, top = 0
    private var weight = F3.zero, weightX = F3.zero, weightY = F3.zero
    private var world = (F3.zero, F3.zero, F3.zero)
    private var normal = (F3.zero, F3.zero, F3.zero)
    private var tint = (F3.zero, F3.zero, F3.zero)
    private var uv = (SIMD2<Float>.zero, SIMD2<Float>.zero, SIMD2<Float>.zero)
    private var uvX = SIMD2<Float>.zero, uvY = SIMD2<Float>.zero
    private var look: Int32 = -1
    private var surface: RasterGloss3D?
    private var relief: RasterRelief3D?

    init(clear: SIMD4<UInt8>) { paint = RasterLane3D.packed(clear) }

    private mutating func load(_ frame: RasterFrame3D, _ gloss: RasterGlossScene3D, _ surfaces: inout [Int32: RasterGloss3D], _ next: UInt32) {
        (id, from) = (next, -4)
        guard next > 0 else { return paint = RasterLane3D.packed(frame.clear) }
        let t = frame.triangles[Int(next) - 1]
        paint = t.isEven ? RasterLane3D.packed(SceneLight3D.bytes(t.even)) : nil
        guard !t.isEven else { return }
        let a = frame.vertices[Int(t.a)], b = frame.vertices[Int(t.b)], c = frame.vertices[Int(t.c)]
        (turned, left, top) = (t.turned ? -1 : 1, Int(t.minX), Int(t.minY))
        (weight, weightX, weightY) = (t.weight, t.weightX, t.weightY)
        world = (a.world, b.world, c.world)
        normal = (a.normal, b.normal, c.normal)
        tint = (F3(a.color.x, a.color.y, a.color.z), F3(b.color.x, b.color.y, b.color.z), F3(c.color.x, c.color.y, c.color.z))
        uv = (a.uv, b.uv, c.uv)
        uvX = a.uv * t.weightX.x + b.uv * t.weightX.y + c.uv * t.weightX.z
        uvY = a.uv * t.weightY.x + b.uv * t.weightY.y + c.uv * t.weightY.z
        defer { relief = surface?.relief == nil ? nil : RasterRelief3D(a, b, c, isUpsideDown: true) }
        guard t.surface != look else { return }
        look = t.surface
        surface = surfaces[look] ?? gloss.surfaces[Int(look)]
        guard let shared = surface, shared.hasPictures, surfaces[look] == nil else { return }
        surface = shared.forOneLane
        surfaces[look] = surface
    }

    @inline(__always)
    mutating func color(_ frame: RasterFrame3D, _ gloss: RasterGlossScene3D, _ surfaces: inout [Int32: RasterGloss3D], _ next: UInt32, x: Int, y: Int,
                        _ owner: [SIMD4<UInt32>], _ row: Int) -> UInt32 {
        if next != id { load(frame, gloss, &surfaces, next) }
        if let paint { return paint }
        let place = y &* (2 * SceneRaster3D.maxSide) &+ x
        if UInt(bitPattern: place &- from) >= 4 {
            var seen = SIMDMask<SIMD4<Int32>>(repeating: true)
            for i in 1..<4 { seen[i] = x + i < frame.width && any(owner[row + x + i] .== next) }
            (from, colors) = (place, shaded(gloss, Float(x - left), Float(y - top), seen))
        }
        return colors[(place &- from) & 3]
    }

    @inline(never)
    private func shaded(_ gloss: RasterGlossScene3D, _ x: Float, _ y: Float, _ seen: SIMDMask<SIMD4<Int32>>) -> SIMD4<UInt32> {
        guard let surface else { return .zero }
        var shares = RasterQuad3D(weight, weightX, weightY, shares: RasterQuad3D(F4(repeating: 1), F4(0, 1, 2, 3) + x, F4(repeating: y)))
        let sum: F4 = shares.x + shares.y + shares.z, isInside = sum .> 0, third = F4(repeating: 1 / 3)
        shares = shares / sum
        shares = RasterQuad3D(third.replacing(with: shares.x, where: isInside), third.replacing(with: shares.y, where: isInside),
                              third.replacing(with: shares.z, where: isInside))
        var albedo = RasterQuad3D(tint.0, tint.1, tint.2, shares: shares), emission = RasterQuad3D(F4.zero)
        if surface.hasPictures {
            let at = RasterPoint3D(shares.mixed(uv.0.x, uv.1.x, uv.2.x), shares.mixed(uv.0.y, uv.1.y, uv.2.y))
            var across = RasterPoint3D(F4.zero, F4.zero), down = across
            if surface.isReduced {
                @inline(__always)
                func slope(_ step: Float, _ part: F4, _ total: Float) -> F4 {
                    let moved: F4 = (step - part * total) / sum
                    return F4.zero.replacing(with: moved, where: isInside)
                }
                let totalX = weightX.x + weightX.y + weightX.z, totalY = weightY.x + weightY.y + weightY.z
                across = RasterPoint3D(slope(uvX.x, at.x, totalX), slope(uvX.y, at.y, totalX))
                down = RasterPoint3D(slope(uvY.x, at.x, totalY), slope(uvY.y, at.y, totalY))
            }
            if let texture = surface.texture { albedo = albedo * texture.sample(at, across: across, down: down, seen: seen).color }
            emission = surface.glowing(at, across: across, down: down, seen: seen)
        }
        var bent = RasterQuad3D(normal.0, normal.1, normal.2, shares: shares), finish = surface.finishing
        if surface.relief != nil || surface.finish != nil {
            let u = shares.mixed(uv.0.x, uv.1.x, uv.2.x), v: F4 = 1 - shares.mixed(uv.0.y, uv.1.y, uv.2.y)
            if let relief, let texels = surface.relief?.sample(u, v, seen) { bent = relief.normal(bent, texels, scale: surface.reliefScale) }
            if let texels = surface.finish?.sample(u, v, seen) { finish = surface.finishing(texels) }
        }
        let facing = bent.unit * F4(repeating: turned)
        let place = RasterQuad3D(world.0, world.1, world.2, shares: shares)
        return SceneLight3D.bytes(gloss.color(surface, finish, albedo: albedo, emission: emission, world: place, normal: facing, seen: seen))
    }
}

extension RasterLane3D {
    @inline(__always)
    private static func colors(_ brushes: inout [RasterGlossBrush3D], _ surfaces: inout [Int32: RasterGloss3D], _ frame: RasterFrame3D, _ gloss: RasterGlossScene3D,
                               x: Int, y: Int, _ owner: [SIMD4<UInt32>], _ row: Int) -> SIMD4<UInt32> {
        let ids = owner[row + x]
        var last = brushes[Int(ids.x & 15)].color(frame, gloss, &surfaces, ids.x, x: x, y: y, owner, row), colors = SIMD4(repeating: last)
        guard any(ids .!= ids.x) else { return colors }
        for s in 1..<4 {
            if ids[s] != ids[s - 1] { last = brushes[Int(ids[s] & 15)].color(frame, gloss, &surfaces, ids[s], x: x, y: y, owner, row) }
            colors[s] = last
        }
        return colors
    }

    static func shade(_ frame: RasterFrame3D, _ gloss: RasterGlossScene3D, _ columns: Range<Int>, top: Int, bottom: Int, _ owner: [SIMD4<UInt32>], _ pixels: inout [UInt8], _ start: Int) {
        var brushes = [RasterGlossBrush3D](repeating: RasterGlossBrush3D(clear: frame.clear), count: 16)
        var surfaces: [Int32: RasterGloss3D] = [:]
        for y in top..<bottom {
            let row = (y - top) * frame.width
            for x in columns {
                let four = colors(&brushes, &surfaces, frame, gloss, x: x, y: y, owner, row)
                var color = unpacked(four.x)
                if any(four .!= four.x) { color = RasterSpriteBrush3D.resolveLinear(color, unpacked(four.y), unpacked(four.z), unpacked(four.w)) }
                put(color, &pixels, start + (row + x) * 4)
            }
        }
    }

    static func fill(_ frame: RasterFrame3D, _ gloss: RasterGlossScene3D, _ columns: Range<Int>, top: Int, bottom: Int, _ owner: [SIMD4<UInt32>], _ samples: inout [SIMD4<UInt32>]) {
        var brushes = [RasterGlossBrush3D](repeating: RasterGlossBrush3D(clear: frame.clear), count: 16)
        var surfaces: [Int32: RasterGloss3D] = [:]
        for y in top..<bottom {
            let row = (y - top) * frame.width
            for x in columns { samples[row + x] = colors(&brushes, &surfaces, frame, gloss, x: x, y: y, owner, row) }
        }
    }
}
