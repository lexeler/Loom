import Foundation
import LoomCore
import LoomSIMD

struct SceneAtmosphere3D {
    var mist: Float = 0
    var clouds = F4.zero
    var cloudSpeed: F3?
    var casts: Bool { clouds.x > 0 && clouds.w > 0 }

    init(_ fields: LoomRecord? = nil) {
        guard let r = fields else { return }
        mist = Scene3DModel.float(r["mist"], 0).clamped(0...1)
        if case let .record(cr)? = r["cloudShadows"] {
            clouds = F4(Scene3DModel.float(cr["coverage"], 0.5).clamped(0...1), Scene3DModel.float(cr["scale"], 12).clamped(0.5...500),
                        Scene3DModel.float(cr["softness"], 0.5).clamped(0...1), Scene3DModel.float(cr["darkness"], 0.6).clamped(0...1))
            if let l = cr["speed"]?.asList, l.count >= 2 {
                cloudSpeed = F3(Scene3DModel.float(l[0], 0).clamped(-100...100), 0, Scene3DModel.float(l[1], 0).clamped(-100...100))
            }
        } else if r["cloudShadows"]?.isTruthy == true {
            clouds = F4(0.5, 12, 0.5, 0.6)
        }
    }
}

struct RasterClouds3D {
    private let drift: SIMD2<Float>
    private let scale: Float
    private let darkness: Float
    private let low: Float
    private let width: Float

    init(_ clouds: F4, drift: SIMD2<Double>) {
        self.drift = SIMD2<Float>(drift)
        scale = max(0.5, clouds.y)
        darkness = clouds.w
        let edge = 0.02 + 0.28 * clouds.z
        low = 1 - clouds.x - edge
        width = 2 * edge
    }

    func sunlight(at world: F4) -> Float {
        let p = (SIMD2(world.x, world.z) + drift) / scale
        let n = Self.noise(p) * 0.65 + Self.noise(p * 2.13 + 17.3) * 0.35
        let t = min(1, max(0, (n - low) / width))
        return 1 - darkness * t * t * (3 - 2 * t)
    }

    func sunlight(at world: RasterQuad3D, lit: SIMDMask<SIMD4<Int32>>) -> F4? {
        let x = (F4(repeating: world.x.y).replacing(with: world.x, where: lit) + drift.x) / scale
        let y = (F4(repeating: world.z.y).replacing(with: world.z, where: lit) + drift.y) / scale
        let reach = x * x + y * y
        if any(reach .>= 0x1p36) || any(reach .!= reach) { return nil }
        let n = Self.noise(x, y) * 0.65 + Self.noise(x * 2.13 + 17.3, y * 2.13 + 17.3) * 0.35
        let t = RasterLight3D.share((n - low) / width)
        return 1 - darkness * t * t * (3 - 2 * t)
    }

    @inline(never)
    private static func noise(_ x: F4, _ y: F4) -> F4 {
        let (left, column) = cells(x), (top, row) = cells(y)
        let across = x - left, down = y - top
        let i = across * across * (3 - 2 * across), j = down * down * (3 - 2 * down)
        let right: UInt32 = 0x8da6b343, below: UInt32 = 0xd8163841
        var a: F4, b: F4, c: F4, d: F4
        if any(column .!= column.x) || any(row .!= row.x) {
            let seeds = column &* right &+ row &* below
            (a, b) = (samples(seeds), samples(seeds &+ right))
            (c, d) = (samples(seeds &+ below), samples(seeds &+ (right &+ below)))
        } else {
            let corners = samples(SIMD4(0, right, below, right &+ below) &+ (column.x &* right &+ row.x &* below))
            (a, b) = (F4(repeating: corners.x), F4(repeating: corners.y))
            (c, d) = (F4(repeating: corners.z), F4(repeating: corners.w))
        }
        let upper = a + (b - a) * i, lower = c + (d - c) * i
        return upper + (lower - upper) * j
    }

    @inline(never)
    private static func cells(_ v: F4) -> (corner: F4, index: SIMD4<UInt32>) {
        let near = (v + 0x1.8p23) - 0x1.8p23
        let corner = near.replacing(with: near - 1, where: near .> v)
        let whole = corner + 0x1.8p23
        return (corner, SIMD4(whole.x.bitPattern, whole.y.bitPattern, whole.z.bitPattern, whole.w.bitPattern) &- 0x4b400000)
    }

    @inline(never)
    private static func samples(_ seeds: SIMD4<UInt32>) -> F4 {
        var h = seeds
        h ^= h &>> 15
        h &*= 0x2c1b3c6d
        h ^= h &>> 12
        h &*= 0x297a2d39
        h ^= h &>> 15
        let whole = (h & 0xffff) | 0x4b000000
        return (F4(Float(bitPattern: whole.x), Float(bitPattern: whole.y), Float(bitPattern: whole.z), Float(bitPattern: whole.w)) - 0x1p23) / 65535
    }

    private static func noise(_ p: SIMD2<Float>) -> Float {
        let cell = p.rounded(.down)
        guard let x = Int32(exactly: cell.x), let y = Int32(exactly: cell.y) else { return 0 }
        let f = p - cell
        let s = f * f * (3 - 2 * f)
        let a = sample(x, y), b = sample(x &+ 1, y)
        let c = sample(x, y &+ 1), d = sample(x &+ 1, y &+ 1)
        let top = a + (b - a) * s.x, bottom = c + (d - c) * s.x
        return top + (bottom - top) * s.y
    }

    private static func sample(_ x: Int32, _ y: Int32) -> Float {
        var h = UInt32(bitPattern: x) &* 0x8da6b343 &+ UInt32(bitPattern: y) &* 0xd8163841
        h ^= h >> 15
        h &*= 0x2c1b3c6d
        h ^= h >> 12
        h &*= 0x297a2d39
        h ^= h >> 15
        return Float(h & 0xffff) / 65535
    }
}
