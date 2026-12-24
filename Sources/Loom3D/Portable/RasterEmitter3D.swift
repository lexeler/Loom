import Foundation
import LoomSIMD

extension EmitterInstance3D {
    func corners(in view: SceneView3D, facing: F3?) -> (F3, F3, F3, F3) {
        let center = F3(place.x, place.y, place.z)
        let trail = F3(motion.x, motion.y, motion.z)
        var across = view.right, along = view.up, tail = F3.zero
        if simd_dot(trail, trail) > 1e-12 {
            let back = simd_cross(across, along)
            let axis = facing ?? trail, side = simd_cross(back, axis)
            across = simd_dot(side, side) > 1e-6 * simd_dot(axis, axis) ? simd_normalize(side) : -view.right
            along = simd_cross(across, back)
            tail = facing.map { $0 * simd_length(trail) } ?? trail
        } else {
            if let n = facing {
                let reference = abs(n.z) < 0.999 ? F3(0, 0, -1) : F3(-1, 0, 0)
                along = simd_normalize(reference - n * simd_dot(reference, n))
                across = simd_cross(along, n)
            }
            let c = cos(motion.w), s = sin(motion.w)
            (across, along) = (across * c + along * s, along * c - across * s)
        }
        let dx = across * place.w, dy = along * place.w
        let lower = center - dy, upper = center + dy + tail
        return (lower - dx, lower + dx, upper - dx, upper + dx)
    }
}

struct RasterEmission3D {
    let sprite: SceneSprite3D
    let extra: F4
    let color: F4
    let additive: Bool
    let linear: Bool
}

protocol RasterOverlay3D {
    static var writesDepth: Bool { get }
    func color(_ weight: F3) -> F4
    func blend(_ source: F4, over target: SIMD4<UInt8>) -> SIMD4<UInt8>
}

extension RasterOverlay3D {
    @inline(__always)
    func mix(_ source: F4, _ target: SIMD4<UInt8>, keeping scale: Float) -> SIMD4<UInt8> {
        let under = F4(Float(target.x), Float(target.y), Float(target.z), Float(target.w))
        let bytes = pointwiseMin(F4(repeating: 255), source * 255 + under * scale + 0.5)
        return SIMD4(UInt8(bytes.x), UInt8(bytes.y), UInt8(bytes.z), UInt8(bytes.w))
    }
}

struct RasterSpriteBrush3D: RasterOverlay3D {
    static let writesDepth = false

    private let paint: SpritePaint3D?
    private let blending: SpriteBlend3D
    private let u: F3
    private let v: F3

    init(_ frame: RasterFrame3D, _ t: RasterTriangle3D) {
        let emission = frame.emissions[Int(t.surface)]
        let a = frame.vertices[Int(t.a)], b = frame.vertices[Int(t.b)], c = frame.vertices[Int(t.c)]
        u = F3(a.uv.x, b.uv.x, c.uv.x)
        v = F3(a.uv.y, b.uv.y, c.uv.y)
        let center = (a.uv + b.uv + c.uv) / 3
        let inverse = (1 / a.screen.w + 1 / b.screen.w + 1 / c.screen.w) / 3
        let du = u - center.x, dv = v - center.y
        func slope(_ delta: F3) -> SIMD2<Float> {
            SIMD2(simd_dot(delta, du), simd_dot(delta, dv)) * inverse
        }
        let level = emission.sprite.level(dx: slope(t.weightX), dy: slope(t.weightY), extra: emission.extra)
        paint = SpritePaint3D(emission.sprite, extra: emission.extra, color: emission.color, level: level, linear: emission.linear)
        blending = SpriteBlend3D(additive: emission.additive, linear: emission.linear)
    }

    func color(_ weight: F3) -> F4 {
        let sum = weight.sum()
        guard sum > 0, let paint else { return .zero }
        return paint.color(SIMD2(simd_dot(weight, u), simd_dot(weight, v)) / sum)
    }

    static let decoded: [Float] = (0...255).map { SceneLight3D.linear(Float($0) / 255) }

    static func resolveLinear(_ a: SIMD4<UInt8>, _ b: SIMD4<UInt8>, _ c: SIMD4<UInt8>, _ d: SIMD4<UInt8>) -> SIMD4<UInt8> {
        if a == b && b == c && c == d { return a }
        let light = SpriteLight3D.shared
        let sum = light.decoded(a) + light.decoded(b) + light.decoded(c) + light.decoded(d)
        let alpha = (Int(a.w) + Int(b.w) + Int(c.w) + Int(d.w) + 2) / 4
        return light.encoded(sum * 0.25, alpha: UInt8(alpha))
    }

    @inline(__always)
    func blend(_ source: F4, over target: SIMD4<UInt8>) -> SIMD4<UInt8> { blending.blend(source, over: target) }
}

struct SpriteBlend3D {
    private let additive: Bool
    private let light: SpriteLight3D?

    init(additive: Bool, linear: Bool) {
        self.additive = additive
        light = linear ? .shared : nil
    }

    @inline(__always)
    func blend(_ source: F4, over target: SIMD4<UInt8>) -> SIMD4<UInt8> {
        let scale = additive ? 1 : 1 - source.w
        guard let light else { return (source * 255 + F4(whole: target) * scale + 0.5).bytes }
        let alpha = min(255, source.w * 255 + Float(target.w) * scale) + 0.5
        return light.encoded(source + light.decoded(target) * scale, alpha: UInt8(alpha))
    }
}

private extension SIMD4<Float> {
    @inline(__always)
    var bytes: SIMD4<UInt8> {
        let level = replacing(with: 255, where: self .> 255), near = level + 0x1p23
        let whole = near.replacing(with: near - 1, where: near - 0x1p23 .> level)
        return SIMD4<UInt8>(truncatingIfNeeded: SIMD4<UInt32>(whole.x.bitPattern, whole.y.bitPattern, whole.z.bitPattern, whole.w.bitPattern))
    }
}

final class SpriteLight3D: Sendable {
    static let shared = SpriteLight3D()

    private static let first = 0x3900

    private let levels: [Float]
    private let codes: [(code: UInt8, next: Float)]

    private init() {
        func code(_ light: Float) -> UInt8 { UInt8(min(1, SceneSprite3D.encoded(light)) * 255 + 0.5) }
        levels = RasterSpriteBrush3D.decoded
        codes = (Self.first..<0x3F80).map { place in
            let from = UInt32(place) << 16, start = code(Float(bitPattern: from))
            var low = from, high = from + 0xFFFF
            guard code(Float(bitPattern: high)) > start else { return (start, .infinity) }
            while high - low > 1 {
                let middle = (low + high) / 2
                if code(Float(bitPattern: middle)) > start { high = middle } else { low = middle }
            }
            return (start, Float(bitPattern: high))
        }
    }

    @inline(__always)
    func decoded(_ color: SIMD4<UInt8>) -> F4 { F4(levels[Int(color.x)], levels[Int(color.y)], levels[Int(color.z)], 0) }

    @inline(__always)
    func encoded(_ light: F4, alpha: UInt8) -> SIMD4<UInt8> { SIMD4(code(light.x), code(light.y), code(light.z), alpha) }

    @inline(__always)
    private func code(_ light: Float) -> UInt8 {
        let place = Int(light.bitPattern >> 16) - Self.first
        guard place >= 0 else { return 0 }
        guard place < codes.count else { return 255 }
        let (code, next) = codes[place]
        return light >= next ? code + 1 : code
    }
}
