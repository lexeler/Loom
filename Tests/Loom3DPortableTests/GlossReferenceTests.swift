import Foundation
@testable import Loom3D
@testable import LoomCore
import LoomSIMD
import XCTest

final class GlossReferenceTests: XCTestCase {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ state >> 31
        }

        mutating func number(_ range: ClosedRange<Float>) -> Float { Float.random(in: range, using: &self) }
        mutating func whole(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &self) }
        mutating func point(_ reach: Float) -> SIMD2<Float> { SIMD2(number(-reach...reach), number(-reach...reach)) }
        mutating func corner(_ reach: Float) -> F3 { F3(number(-reach...reach), number(-reach...reach), number(-reach...reach)) }
        mutating func color() -> F4 { F4(number(0...1), number(0...1), number(0...1), number(0...1)) }

        mutating func picture(_ width: Int, _ height: Int, isGrey: Bool) throws -> SceneSprite3D {
            var bytes: [UInt8] = []
            for _ in 0..<width * height {
                let alpha = whole(0...3) == 0 ? 0 : whole(0...255), grey = whole(0...255) * alpha / 255
                for _ in 0..<3 { bytes.append(UInt8(isGrey ? grey : whole(0...255) * alpha / 255)) }
                bytes.append(UInt8(alpha))
            }
            return try XCTUnwrap(SceneSprite3D(width: width, height: height, bgra: bytes))
        }

        mutating func pictures() throws -> [SceneSprite3D] {
            [try picture(32, 32, isGrey: true), try picture(24, 7, isGrey: false), try picture(1, 1, isGrey: false), try picture(64, 16, isGrey: false)]
        }
    }

    private struct Reference {
        let frame: RasterFrame3D
        let scene: RasterGlossScene3D

        private func graze(_ facing: Float) -> Float {
            let part = 1 - facing, squared = part * part
            return squared * squared * part
        }

        private func peak(_ facing: Float, _ spread: Float) -> Float {
            let squared = spread * spread, part = facing * facing * (squared - 1) + 1
            return squared / (part * part)
        }

        private func add(_ sums: inout (diffuse: F4, specular: F4), _ surface: RasterGloss3D, _ towards: F4, _ power: F4, _ normal: F4, _ towardsEye: F4, _ mirror: F4, _ eyed: Float) {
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
            sums.diffuse += power * lit
            sums.specular += power * lit * reflected
        }

        private func lit(_ surface: RasterGloss3D, _ albedo: F4, _ emission: F4, _ world: F4, _ normal: F4) -> F4 {
            guard surface.isLit else { return albedo + emission }
            let towardsEye = RasterLight3D.unit(scene.eye - world), plastic = F4(repeating: RasterLight3D.plasticReflectance)
            let mirror = plastic + (albedo - plastic) * surface.metalness, facing = RasterLight3D.dot(normal, towardsEye), eyed = max(facing, 1e-4)
            var sums = (diffuse: F4.zero, specular: F4.zero)
            if scene.sun != .zero { add(&sums, surface, scene.towardsSun, scene.sun, normal, towardsEye, mirror, eyed) }
            for point in scene.points {
                let offset = point.place - world, squared = max(RasterLight3D.dot(offset, offset), 1e-4), share = squared / (point.range * point.range)
                guard share < 1 else { continue }
                let window = 1 - share * share
                add(&sums, surface, offset / squared.squareRoot(), point.color * (window * window / squared), normal, towardsEye, mirror, eyed)
            }
            let matte = albedo * (1 - surface.metalness)
            var color = matte * sums.diffuse + sums.specular + albedo * scene.ambient + emission
            if surface.fill > 0 {
                let rough = surface.spread
                let bounced = matte * (F4(repeating: 1 - 0.2772 * rough) + matte * (0.3631 * rough))
                color += bounced * (surface.fill * (1 - (1 - 1.1 * rough) * graze(min(max(facing, 0), 1))))
            }
            return color
        }

        private func texel(_ map: RasterGloss3D.Map, _ at: SIMD2<Float>, _ across: SIMD2<Float>, _ down: SIMD2<Float>) -> F4 {
            let scale = SIMD2(map.transform.x, map.transform.y), place = at * scale + SIMD2(map.transform.z, map.transform.w)
            return map.sampler.sample(place, across: across * scale, down: down * scale)
        }

        func color(_ id: UInt32, x: Int, y: Int) -> SIMD4<UInt8> {
            guard id > 0 else { return frame.clear }
            let t = frame.triangles[Int(id) - 1]
            guard !t.isEven else { return SceneLight3D.bytes(t.even) }
            let a = frame.vertices[Int(t.a)], b = frame.vertices[Int(t.b)], c = frame.vertices[Int(t.c)], surface = scene.surfaces[Int(t.surface)]
            var share = t.weight + t.weightX * Float(x - Int(t.minX)) + t.weightY * Float(y - Int(t.minY))
            let sum = share.x + share.y + share.z
            share = sum > 0 ? share / sum : F3(repeating: 1 / 3)
            func mixed(_ a: F4, _ b: F4, _ c: F4) -> F4 { a * share.x + b * share.y + c * share.z }
            func moved(_ step: F3, _ at: SIMD2<Float>) -> SIMD2<Float> {
                guard surface.isReduced, sum > 0 else { return .zero }
                let whole = a.uv * step.x + b.uv * step.y + c.uv * step.z, total = step.x + step.y + step.z
                return (whole - at * total) / sum
            }
            let at = a.uv * share.x + b.uv * share.y + c.uv * share.z, across = moved(t.weightX, at), down = moved(t.weightY, at)
            var albedo = mixed(a.color, b.color, c.color), emission = F4.zero
            if let texture = surface.texture { albedo *= texel(texture, at, across, down) }
            if let glow = surface.glow {
                let own = texel(glow, at, across, down), straight = own / max(own.w, 1e-4)
                emission = F4(SceneLight3D.linear(straight.x), SceneLight3D.linear(straight.y), SceneLight3D.linear(straight.z), 0) * (own.w * surface.emission)
            }
            let normal = RasterLight3D.unit(mixed(F4(a.normal, 0), F4(b.normal, 0), F4(c.normal, 0))) * (t.turned ? -1 : 1)
            return SceneLight3D.bytes(lit(surface, albedo, emission, mixed(F4(a.world, 0), F4(b.world, 0), F4(c.world, 0)), normal))
        }
    }

    private func sampler(_ picture: SceneSprite3D, wrap: String, filter: String, decodes: Bool) throws -> RasterSampler3D {
        let map = GlossMap3D(.record(LoomRecord(["asset": .string("a"), "wrap": .string(wrap), "filter": .string(filter)])))
        return RasterSampler3D(picture, try XCTUnwrap(map.picture), decodes: decodes)
    }

    private func map(_ random: inout Generator, _ pictures: [SceneSprite3D], decodes: Bool) throws -> RasterGloss3D.Map? {
        guard random.whole(0...3) > 0 else { return nil }
        let wrap = ["clamp", "repeat", "mirror", "zero"][random.whole(0...3)], filter = ["linear", "trilinear", "trilinear", "nearest"][random.whole(0...3)]
        let own = try sampler(pictures[random.whole(0...3)], wrap: wrap, filter: filter, decodes: decodes)
        return RasterGloss3D.Map(sampler: own, transform: F4(random.number(-3...3), random.number(-3...3), random.number(-1...1), random.number(-1...1)))
    }

    private func surface(_ random: inout Generator, _ pictures: [SceneSprite3D]) throws -> RasterGloss3D {
        var surface = RasterGloss3D(Gloss3D(), texture: nil, glow: nil, time: 0)
        let rough = random.number(0.089...1), smooth = random.number(0.089...1)
        surface.texture = try map(&random, pictures, decodes: true)
        surface.glow = try map(&random, pictures, decodes: false)
        surface.emission = random.number(0...3)
        surface.metalness = random.number(0...1)
        (surface.spread, surface.coatSpread) = (rough * rough, smooth * smooth)
        surface.coat = max(0, random.number(-1...1))
        surface.fill = max(0, random.number(-1...1))
        surface.isLit = random.whole(0...9) > 0
        return surface
    }

    func testFourPixelsOfAGlossySurfaceGetTheColorsOfTheOnePixelFormula() throws {
        var random = Generator(state: 7), shown = Set<SIMD4<UInt8>>()
        let pictures = try random.pictures(), width = 24, top = 16, bottom = 28, columns = 2..<24, edge = RasterEdge3D(.zero, .zero)
        for step in 0..<80 {
            var frame = RasterFrame3D(), scene = RasterGlossScene3D(SceneLights3D([]), eye: random.corner(6), sprites: [:], time: 0)
            (frame.width, frame.height, frame.clear) = (width, bottom, SIMD4(9, 60, 200, UInt8(step)))
            if step % 4 == 0 { scene.sun = .zero }
            scene.points = (0..<step % 5).map { _ in (F4(random.corner(5), 0), random.number(1...9), random.color() * 6) }
            for _ in 0..<6 { scene.surfaces.append(try surface(&random, pictures)) }
            let reach: Float = step % 8 == 0 ? 1e9 : step % 3 == 0 ? 40 : 2
            for i in 0..<60 {
                let normal = i % 20 == 0 ? F3.zero : random.corner(1)
                frame.vertices.append(RasterVertex3D(clip: F4(0, 0, 0, 1), world: random.corner(4), normal: normal, color: random.color(), uv: random.point(reach), half: .zero))
            }
            (frame.vertices[1].uv.x, frame.vertices[2].uv.y) = (.nan, .infinity)
            for i in 0..<40 {
                let a = Int32(random.whole(0...59)), b = Int32(random.whole(0...59)), c = Int32(random.whole(0...59)), size = random.number(0...0.1)
                let minX = Int32(random.whole(0...width)), minY = Int32(random.whole(0...bottom)), weight = random.corner(1) + F3(repeating: 0.9)
                frame.triangles.append(RasterTriangle3D(a: a, b: b, c: c, surface: Int32(i % 6), turned: i % 3 == 0, isEven: i % 10 == 9, even: random.color(),
                                                        minX: minX, maxX: minX, minY: minY, maxY: minY, edges: (edge, edge, edge), depth: .zero,
                                                        weight: weight, weightX: random.corner(size), weightY: random.corner(size)))
            }
            var owner: [SIMD4<UInt32>] = [], id: UInt32 = 0
            for _ in 0..<width * (bottom - top) {
                if random.whole(0...4) == 0 { id = UInt32(random.whole(0...40)) }
                var ids = SIMD4<UInt32>(repeating: id)
                if random.whole(0...5) == 0 { for s in random.whole(0...3)..<4 { ids[s] = UInt32(random.whole(0...40)) } }
                owner.append(ids)
            }
            var pixels = [UInt8](repeating: 7, count: owner.count * 4 + 8), samples = [SIMD4<UInt32>](repeating: SIMD4(repeating: 7), count: owner.count)
            RasterLane3D.shade(frame, scene, columns, top: top, bottom: bottom, owner, &pixels, 8)
            RasterLane3D.fill(frame, scene, columns, top: top, bottom: bottom, owner, &samples)
            let reference = Reference(frame: frame, scene: scene)
            for i in owner.indices {
                let x = i % width, y = top + i / width, at = 8 + i * 4, own = SIMD4(pixels[at], pixels[at + 1], pixels[at + 2], pixels[at + 3])
                var colors = [SIMD4<UInt8>](repeating: SIMD4(repeating: 7), count: 4), packed = SIMD4<UInt32>(repeating: 7)
                if columns.contains(x) {
                    colors = (0..<4).map { reference.color(owner[i][$0], x: x, y: y) }
                    packed = SIMD4(RasterLane3D.packed(colors[0]), RasterLane3D.packed(colors[1]), RasterLane3D.packed(colors[2]), RasterLane3D.packed(colors[3]))
                }
                let expected = RasterSpriteBrush3D.resolveLinear(colors[0], colors[1], colors[2], colors[3])
                guard own == expected, samples[i] == packed else {
                    return XCTFail("\(own) and \(samples[i]) instead of \(expected) and \(packed) for \(owner[i]) at \(x) \(y) of \(step)")
                }
                shown.insert(own)
            }
        }
        XCTAssertGreaterThan(shown.count, 1_000)
    }

    func testFourPointsOfAPictureGetTheColorsOfTheOnePointSampler() throws {
        var random = Generator(state: 3), shown = Set<F4>()
        for picture in try random.pictures() {
            for wrap in ["clamp", "repeat", "mirror", "zero"] {
                for filter in ["linear", "nearest", "trilinear"] {
                    let own = try sampler(picture, wrap: wrap, filter: filter, decodes: random.whole(0...1) == 0), lane = own.forOneLane
                    for step in 0..<200 {
                        var at = RasterPoint3D(.zero, .zero), across = at, down = at, seen = SIMDMask<SIMD4<Int32>>(repeating: false)
                        let reach = pow(10, random.number(-2...(step % 5 == 0 ? 9 : 1))), size = pow(10, random.number(-4...1))
                        let slope = random.point(size), fall = random.point(size)
                        for i in 0..<4 {
                            let uv = random.point(reach), x = slope * random.number(0.97...1.03), y = step % 4 == 0 ? random.point(size) : fall
                            (at.x[i], at.y[i], across.x[i], across.y[i], down.x[i], down.y[i]) = (uv.x, uv.y, x.x, x.y, y.x, y.y)
                            if step % 40 == i { at.x[i] = .nan }
                            if step % 40 == i + 4 { at.y[i] = -.infinity }
                            if step % 40 == i + 8 { down.x[i] = .infinity }
                            if step % 40 == i + 12 { across.y[i] = .nan }
                            seen[i] = random.whole(0...3) > 0
                        }
                        let four = lane.sample(at, across: across, down: down, seen: seen)
                        for i in 0..<4 {
                            let point = F4(four.color.x[i], four.color.y[i], four.color.z[i], four.alpha[i])
                            let expected = seen[i] ? own.sample(at[i], across: across[i], down: down[i]) : .zero
                            guard point == expected else { return XCTFail("\(point) instead of \(expected) for \(wrap) \(filter) \(at) \(across) \(down)") }
                            shown.insert(point)
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(shown.count, 5_000)
    }
}
