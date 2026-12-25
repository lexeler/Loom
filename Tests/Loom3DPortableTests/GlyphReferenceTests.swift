import Foundation
@testable import Loom3D
import LoomSIMD
import XCTest

final class GlyphReferenceTests: XCTestCase {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ state >> 31
        }

        mutating func number(_ range: ClosedRange<Float>) -> Float { Float.random(in: range, using: &self) }
        mutating func point(_ reach: Float) -> SIMD2<Float> { SIMD2(number(-reach...reach), number(-reach...reach)) }
        mutating func corner(_ reach: Float) -> F3 { F3(number(-reach...reach), number(-reach...reach), number(-reach...reach)) }
        mutating func image() -> [UInt8] { (0..<RasterGlyph3D.width * RasterGlyph3D.height).map { _ in UInt8.random(in: 0...255, using: &self) } }
    }

    private struct Reference {
        var levels: [(width: Int, height: Int, pixels: [UInt8])]

        init(_ image: [UInt8]) {
            levels = [(RasterGlyph3D.width, RasterGlyph3D.height, image)]
            while let last = levels.last, last.width > 1 || last.height > 1 {
                let w = max(1, last.width / 2), h = max(1, last.height / 2)
                func pixel(_ x: Int, _ y: Int) -> Int { Int(last.pixels[min(y, last.height - 1) * last.width + min(x, last.width - 1)]) }
                let pixels = (0..<w * h).map { i -> UInt8 in
                    let x = i % w * 2, y = i / w * 2
                    return UInt8((pixel(x, y) + pixel(x + 1, y) + pixel(x, y + 1) + pixel(x + 1, y + 1) + 2) / 4)
                }
                levels.append((w, h, pixels))
            }
        }

        func sample(_ level: Int, _ uv: SIMD2<Float>) -> Float {
            let (width, height, pixels) = levels[level]
            let x = (uv.x * Float(width) - 0.5).clamped(0...Float(width - 1)), y = (uv.y * Float(height) - 0.5).clamped(0...Float(height - 1))
            let i = Int(x), j = Int(y), right = min(i + 1, width - 1), below = min(j + 1, height - 1), dx = x - Float(i), dy = y - Float(j)
            let a = Float(pixels[j * width + i]) * (1 - dx) + Float(pixels[j * width + right]) * dx
            let b = Float(pixels[below * width + i]) * (1 - dx) + Float(pixels[below * width + right]) * dx
            return (a * (1 - dy) + b * dy) / 255
        }

        func ink(_ uv: SIMD2<Float>, _ dx: SIMD2<Float>, _ dy: SIMD2<Float>) -> Float {
            let size = SIMD2(Float(RasterGlyph3D.width), Float(RasterGlyph3D.height)), x = dx * size, y = dy * size
            let xx = (x * x).sum(), yy = (y * y).sum()
            guard uv.x.isFinite, uv.y.isFinite, xx.isFinite, yy.isFinite else { return 0 }
            let texels = max(xx, yy).squareRoot(), minor = max(1, min(xx, yy).squareRoot())
            let taps = max(1, Int(min(4, texels / minor).rounded()))
            let lod = min(Float(levels.count - 1), log2(max(minor, texels / Float(taps)))), level = Int(lod), part = lod - Float(level)
            var sum: Float = 0
            for tap in 0..<taps {
                let at = uv + (xx > yy ? dx : dy) * ((Float(tap) + 0.5) / Float(taps) - 0.5), near = sample(level, at)
                sum += part > 0 ? near + (sample(level + 1, at) - near) * part : near
            }
            let a = sum / Float(taps), sharp = min(1, max(0, (a - 0.45) * 1.6 / min(1, max(texels, 0.04)) + 0.5))
            return sharp + (min(1, a * 1.25) - sharp) * min(1, max(0, texels - 1.5))
        }
    }

    func testFourPointsGetTheCoverageOfTheOnePointFormula() throws {
        var random = Generator(state: 11), inked = 0
        let images = (0..<3).map { _ in random.image() }, references = images.map(Reference.init)
        let glyphs = try images.map { try XCTUnwrap(RasterGlyph3D($0)) }
        XCTAssertEqual(glyphs.map(\.texels.count), Array(repeating: RasterGlyph3D.texelCount, count: 3))
        let texels = [UInt32](repeating: 0, count: RasterGlyph3D.texelCount) + glyphs.flatMap(\.texels)
        for step in 0..<12_000 {
            var letters = SIMD4<Int32>.zero, at = RasterPoint3D(.zero, .zero), dx = at, dy = at, seen = SIMDMask<SIMD4<Int32>>(repeating: false), expected = F4.zero
            let reach = random.number(0.0001...1), size = pow(10, random.number(-4...2))
            for i in 0..<4 {
                let uv = SIMD2<Float>(repeating: 0.5) + random.point(reach), across = random.point(size), down = random.point(size * reach), letter = Int(random.next() % 4)
                letters[i] = Int32(letter * RasterGlyph3D.texelCount)
                (at.x[i], at.y[i], dx.x[i], dx.y[i], dy.x[i], dy.y[i]) = (uv.x, uv.y, across.x, across.y, down.x, down.y)
                if step % 50 == i { dy.x[i] = .infinity }
                if step % 50 == i + 4 { at.y[i] = .nan }
                if step % 50 == i + 8 { dx.x[i] = 3e30 }
                seen[i] = step % 3 > 0 || random.next() % 2 == 0
                if seen[i], letter > 0 { expected[i] = references[letter - 1].ink(at[i], dx[i], dy[i]) }
            }
            let ink = RasterGlyph3D.ink(texels, letters, at, dx, dy, seen: seen)
            guard ink == expected else { return XCTFail("\(ink) instead of \(expected) for \(at) \(dx) \(dy)") }
            inked += any(ink .> F4.zero) ? 1 : 0
        }
        XCTAssertGreaterThan(inked, 6_000)
    }

    func testFourPointsOfASurfaceGetTheLettersOfTheOnePointFormula() throws {
        var random = Generator(state: 5), references: [String: Reference] = [:], inks = Set<Float>()
        let model = Scene3DModel(), atlas = RasterGlyphs3D(), cell = SIMD2<Float>(0.1, 0.15)
        var g = GlyphGPU()
        (g.cellFillGrain, g.countSparseInk) = (F4(cell.x, cell.y, 0.2, 0.6), F4(8, 0.3, 1, 0))
        g.codes = SIMD4(0x4443_4241, 0x4847_4645, 0, 0)
        model.glyphTable = [GlyphGPU(), g]
        atlas.begin(model, SceneView3D()) { text, _, _, _ in
            guard text != "C" else { return nil }
            let image = random.image()
            references[text] = Reference(image)
            return image
        }
        var surface = RasterSurface3D(material: RasterSurface3D.glyphs, roughness: 0, metalness: 0)
        surface.glyph = 1
        for step in 0..<4_000 {
            let reach: Float = step % 9 == 0 ? 5e8 : 3, card = step % 11 == 0 ? UInt32(step) &* 0x9E37_79B9 | 1 : 0
            let corners = (0..<3).map { _ in RasterGlyphs3D.Vertex(point: random.corner(reach), normal: random.corner(1), card: card) }
            let vertices = corners.map { corner in
                var v = RasterVertex3D(clip: F4(0, 0, 0, 1), world: .zero, normal: .zero, color: .zero, half: .zero)
                v.glyph = atlas.append(corner)
                return v
            }
            let triangle = try XCTUnwrap(atlas.triangle(vertices[0], vertices[1], vertices[2], surface)), size = pow(10, random.number(-4...0))
            let dx = random.corner(size), dy = random.corner(size), edge = RasterEdge3D(.zero, .zero), sum = F4(1, 2, 0.5, step % 5 == 0 ? 0 : 1)
            let t = RasterTriangle3D(a: 0, b: 1, c: 2, surface: 0, turned: false, isEven: false, even: .zero, minX: 0, maxX: 0, minY: 0, maxY: 0,
                                     edges: (edge, edge, edge), depth: .zero, weight: .zero, weightX: dx, weightY: dy)
            func marks(_ share: F3, _ dx: F3, _ dy: F3) -> (ink: Float, grain: Float) {
                func mixed(_ part: KeyPath<RasterGlyphs3D.Vertex, F3>, _ share: F3) -> F3 {
                    corners[0][keyPath: part] * share.x + corners[1][keyPath: part] * share.y + corners[2][keyPath: part] * share.z
                }
                let point = mixed(\.point, share), n = mixed(\.normal, share), x = abs(n.x), y = abs(n.y), z = abs(n.z)
                func plane(_ v: F3) -> SIMD2<Float> {
                    if card != 0 { return SIMD2(v.x, v.y) }
                    if y >= x, y >= z { return SIMD2(v.x, n.y >= 0 ? v.z : -v.z) / cell }
                    return (x >= z ? SIMD2(n.x >= 0 ? -v.z : v.z, -v.y) : SIMD2(n.z >= 0 ? v.x : -v.x, -v.y)) / cell
                }
                var uv = plane(point), hash = card
                var grain: Float { 1 + (Float(hash >> 24) / 255 - 0.5) * 0.6 }
                if card == 0 {
                    let corner = uv.rounded(.down)
                    guard let x = Int32(exactly: corner.x), let y = Int32(exactly: corner.y) else { return (0, 1) }
                    hash = RasterGlyphs3D.hash(UInt32(bitPattern: x), UInt32(bitPattern: y))
                    uv -= corner
                    if Float(hash >> 16 & 255) / 255 < 0.3 { return (0, grain) }
                }
                let letter = String(UnicodeScalar(UInt8(65 + ((hash & 65535) * 8) >> 16)))
                return (references[letter]?.ink(uv, plane(mixed(\.point, dx) - point * dx.sum()), plane(mixed(\.point, dy) - point * dy.sum())) ?? 0, grain)
            }
            let seen = (SIMD4<Int32>(1, 2, 4, 8) & Int32(step % 16)) .!= SIMD4<Int32>.zero
            var shares = RasterQuad3D(.zero)
            for i in 0..<4 {
                let share = seen[i] ? random.corner(1) : F3(.nan, .infinity, 1e30)
                (shares.x[i], shares.y[i], shares.z[i]) = (share.x, share.y, share.z)
            }
            let four = triangle.sample(shares, t, sum, world: shares, normal: shares, light: RasterLight3D(), seen: seen)
            for i in 0..<4 where seen[i] {
                let inverse = sum[i] > 0 ? 1 / sum[i] : 0, one = marks(shares[i], dx * inverse, dy * inverse)
                guard four.ink[i] == one.ink, four.grain[i] == one.grain else { return XCTFail("\(step) \(i): \(four) instead of \(one)") }
                inks.insert(one.ink)
            }
        }
        XCTAssertGreaterThan(inks.count, 1_000)
    }

    func testALaneReadsTheSameLettersFromASheetOfItsOwn() throws {
        var random = Generator(state: 7), masks = 0
        let model = Scene3DModel(), shared = RasterGlyphs3D()
        var g = GlyphGPU()
        (g.cellFillGrain, g.countSparseInk, g.live) = (F4(0.1, 0.15, 0.2, 0.6), F4(4, 0.3, 1, 0), F4(3, 0, 2, 1))
        g.codes = SIMD4(0x4443_4241, 0, 0, 0)
        model.glyphTable = [GlyphGPU(), g]
        func begin(_ view: SceneView3D) {
            shared.begin(model, view) { _, _, _, _ in
                masks += 1
                return random.image()
            }
        }
        var view = SceneView3D()
        (view.frost, view.wetness) = (0.4, 0.7)
        begin(view)
        var surface = RasterSurface3D(material: RasterSurface3D.glyphs, roughness: 0, metalness: 0)
        surface.glyph = 1
        let corners = (0..<3).map { _ in
            var v = RasterVertex3D(clip: F4(0, 0, 0, 1), world: .zero, normal: .zero, color: .zero, half: .zero)
            v.glyph = shared.append(RasterGlyphs3D.Vertex(point: random.corner(3), normal: random.corner(1)))
            return v
        }
        let lanes = (0..<2).map { _ in RasterGlyphs3D(sharing: shared) }
        let triangles = try ([shared] + lanes).map { try XCTUnwrap($0.triangle(corners[0], corners[1], corners[2], surface)) }
        XCTAssertEqual(Set(triangles.map { ObjectIdentifier($0.atlas) }).count, 3)
        for triangle in triangles {
            XCTAssertEqual([triangle.atlas.frost, triangle.atlas.wetness], [0.4, 0.7])
            XCTAssertEqual(triangle.atlas.time, shared.sheet?.time)
        }
        let edge = RasterEdge3D(.zero, .zero), all = SIMDMask<SIMD4<Int32>>(repeating: true)
        var inks = Set<Float>()
        for _ in 0..<300 {
            let t = RasterTriangle3D(a: 0, b: 1, c: 2, surface: 0, turned: false, isEven: false, even: .zero, minX: 0, maxX: 0, minY: 0, maxY: 0,
                                     edges: (edge, edge, edge), depth: .zero, weight: .zero, weightX: random.corner(0.01), weightY: random.corner(0.01))
            var shares = RasterQuad3D(.zero)
            for i in 0..<4 {
                let share = random.corner(1)
                (shares.x[i], shares.y[i], shares.z[i]) = (share.x, share.y, share.z)
            }
            let marks = triangles.map { $0.sample(shares, t, F4(repeating: 1), world: shares, normal: shares, light: RasterLight3D(), seen: all) }
            for lane in marks.dropFirst() {
                XCTAssertEqual(lane.ink, marks[0].ink)
                XCTAssertEqual(lane.grain, marks[0].grain)
            }
            for i in 0..<4 { inks.insert(marks[0].ink[i]) }
        }
        XCTAssertGreaterThan(inks.count, 100)
        let first = try XCTUnwrap(shared.sheet), drawn = masks
        begin(SceneView3D())
        XCTAssertEqual(masks, drawn)
        XCTAssertFalse(shared.sheet === first)
        XCTAssertEqual(shared.sheet?.texels, first.texels)
        XCTAssertEqual(shared.sheet?.frost, 0)
    }
}
