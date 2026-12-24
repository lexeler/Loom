import Foundation
import LoomSIMD

final class RasterGlyph3D {
    static let width = 40, height = 64

    static let texelCount = 3411
    private static let lastLevel: Float = 6

    let texels: [UInt32]
    var bytes: Int { texels.capacity * 4 }

    private static func reduced(_ pixels: [UInt8], width: Int, height: Int) -> [UInt8] {
        let w = max(1, width / 2), h = max(1, height / 2), down = height > 1 ? width : 0
        var next = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let i = y * 2 * width + x * 2, j = i + min(width - 1, 1)
                let sum = Int(pixels[i]) + Int(pixels[j]) + Int(pixels[i + down]) + Int(pixels[j + down])
                next[y * w + x] = UInt8((sum + 2) / 4)
            }
        }
        return next
    }

    convenience init?(_ code: Int, weight: Int, codes: GlyphCodes3D, mask: SceneGlyph3D) {
        let index = code - GlyphCodes3D.firstExtended
        let scalar = index < 0 ? UInt32(code) : codes.scalars.indices.contains(index) ? codes.scalars[index] : 0
        let w = Self.width, h = Self.height
        guard scalar > 32, let character = UnicodeScalar(scalar),
              let pixels = mask(String(character), w, h, weight > 0), pixels.count == w * h, pixels.contains(where: { $0 != 0 }) else { return nil }
        var image = pixels
        if weight == 2 {
            for y in 0..<h {
                for x in 1..<w {
                    let i = y * w + x
                    image[i] = max(pixels[i - 1], pixels[i])
                }
            }
        }
        self.init(image)
    }

    init?(_ image: [UInt8]?) {
        guard var pixels = image, pixels.count == Self.width * Self.height else { return nil }
        var texels: [UInt32] = [], width = Self.width, height = Self.height
        texels.reserveCapacity(Self.texelCount)
        while true {
            for y in 0..<height {
                let row = y * width, below = min(y + 1, height - 1) * width
                for x in 0..<width {
                    let right = min(x + 1, width - 1)
                    let upper = UInt32(pixels[row + x]) | UInt32(pixels[row + right]) << 8, lower = UInt32(pixels[below + x]) | UInt32(pixels[below + right]) << 8
                    texels.append(upper | lower << 16)
                }
            }
            guard width > 1 || height > 1 else { break }
            pixels = Self.reduced(pixels, width: width, height: height)
            (width, height) = (max(1, width / 2), max(1, height / 2))
        }
        self.texels = texels
    }

    func ink(_ uv: SIMD2<Float>, _ dx: SIMD2<Float>, _ dy: SIMD2<Float>) -> Float { Self.ink(texels, 0, uv, dx, dy) }

    private static func size(_ level: Int) -> (width: Int, height: Int, start: Int) {
        switch level {
        case 0: return (40, 64, 0)
        case 1: return (20, 32, 2560)
        case 2: return (10, 16, 3200)
        case 3: return (5, 8, 3360)
        case 4: return (2, 4, 3400)
        case 5: return (1, 2, 3408)
        default: return (1, 1, 3410)
        }
    }

    private struct Level {
        static let all = (0...6).map { level in
            let size = RasterGlyph3D.size(level)
            return Level(width: F4(repeating: Float(size.width)), height: F4(repeating: Float(size.height)), start: F4(repeating: Float(size.start)))
        }

        var width, height, start: F4

        @inline(__always)
        static func at(_ level: F4) -> Level {
            let i = level.smallInteger, first = all[Int(i.x)]
            guard level != F4(repeating: level.x) else { return first }
            let b = all[Int(i.y)], c = all[Int(i.z)], d = all[Int(i.w)]
            return Level(width: F4(first.width.x, b.width.x, c.width.x, d.width.x), height: F4(first.height.x, b.height.x, c.height.x, d.height.x),
                         start: F4(first.start.x, b.start.x, c.start.x, d.start.x))
        }

        @inline(__always)
        func sample(_ texels: [UInt32], _ letter: SIMD4<Int32>, _ at: RasterPoint3D) -> F4 {
            let x = (at.x * width - 0.5).within(width - 1), y = (at.y * height - 0.5).within(height - 1)
            let left = x.wholeBelow, top = y.wholeBelow, place: F4 = start + top * width + left, i = letter &+ place.smallInteger
            let corners = SIMD4(texels[Int(i.x)], texels[Int(i.y)], texels[Int(i.z)], texels[Int(i.w)])
            let dx = x - left, dy = y - top
            let restX: F4 = 1 - dx, restY: F4 = 1 - dy
            let a: F4 = F4(small: corners & 255) * restX + F4(small: (corners &>> 8) & 255) * dx
            let b: F4 = F4(small: (corners &>> 16) & 255) * restX + F4(small: corners &>> 24) * dx
            return (a * restY + b * dy) / 255
        }
    }

    @inline(never)
    static func ink(_ texels: [UInt32], _ letters: SIMD4<Int32>, _ at: RasterPoint3D, _ dx: RasterPoint3D, _ dy: RasterPoint3D,
                    seen: SIMDMask<SIMD4<Int32>>) -> F4 {
        func squared(_ d: RasterPoint3D) -> F4 {
            let x = d.x * Float(width), y = d.y * Float(height)
            return x * x + y * y
        }
        let across = squared(dx), down = squared(dy)
        let place: F4 = at.x * 0 + at.y * 0, slopes: F4 = across * 0 + down * 0, nothing = place + slopes
        let valid: SIMDMask<SIMD4<Int32>> = seen .& (nothing .== F4.zero)
        guard any(valid) else { return .zero }
        let xx = F4.zero.replacing(with: across, where: valid), yy = F4.zero.replacing(with: down, where: valid), isWide = xx .> yy
        let texel = yy.replacing(with: xx, where: isWide).squareRoot(), narrow = xx.replacing(with: yy, where: isWide).squareRoot()
        let minor = narrow.atLeast(1), ratio = texel / minor
        var taps = F4(repeating: 1)
        taps.replace(with: 2, where: ratio .>= 1.5)
        taps.replace(with: 3, where: ratio .>= 2.5)
        taps.replace(with: 4, where: ratio .>= 3.5)
        let detail = (texel / taps).atLeast(minor)
        var lod = F4.zero
        for i in 0..<4 where detail[i] > 1 { lod[i] = min(lastLevel, log2(detail[i])) }
        lod.replace(with: lod.max(), where: .!valid)
        let level = lod.wholeBelow, part = lod - level, isBetween = part .> 0
        let first = Level.at(level), second = any(isBetween) ? Level.at(level.replacing(with: level + 1, where: isBetween)) : nil
        let axis = RasterPoint3D(dy.x.replacing(with: dx.x, where: isWide), dy.y.replacing(with: dx.y, where: isWide))
        var sum = F4.zero
        for tap in 0..<Int(taps.max()) {
            let share: F4 = (Float(tap) + 0.5) / taps - 0.5, place = RasterPoint3D(at.x + axis.x * share, at.y + axis.y * share)
            var a = first.sample(texels, letters, place)
            if let second { a = a + (second.sample(texels, letters, place) - a) * part }
            sum += F4.zero.replacing(with: a, where: taps .> Float(tap))
        }
        let a = sum / taps
        let edge: F4 = (a - 0.45) * 1.6 / texel.atLeast(0.04).atMost(1)
        let sharp = (edge + 0.5).within(1), plain = (a * 1.25).atMost(1), fade = (texel - 1.5).within(1)
        return F4.zero.replacing(with: sharp + (plain - sharp) * fade, where: valid)
    }

    struct Filter {
        let level: Int
        let mix, sharpness, fade: Float

        init(dx: SIMD2<Float>, dy: SIMD2<Float>) {
            let slot = SIMD2(Float(RasterGlyph3D.width), Float(RasterGlyph3D.height))
            let texels = max(simd_length(dx * slot), simd_length(dy * slot))
            let lod = min(6, log2(max(1, texels)))
            level = Int(lod)
            mix = lod - Float(level)
            sharpness = 1.6 / texels.clamped(0.04...1)
            fade = (texels - 1.5).clamped(0...1)
        }
    }

    @inline(__always)
    private static func sample(_ texels: [UInt32], _ letter: Int, _ uv: SIMD2<Float>, _ size: (width: Int, height: Int, start: Int)) -> Float {
        let width = Float(size.width), height = Float(size.height)
        let x = min(max(uv.x * width - 0.5, 0), width - 1), y = min(max(uv.y * height - 0.5, 0), height - 1)
        let i = Int(x), j = Int(y), dx = x - Float(i), dy = y - Float(j)
        let corners = texels[letter + size.start + j * size.width + i]
        let a: Float = Float(corners & 255) * (1 - dx) + Float((corners >> 8) & 255) * dx
        let b: Float = Float((corners >> 16) & 255) * (1 - dx) + Float(corners >> 24) * dx
        return (a * (1 - dy) + b * dy) / 255
    }

    static func ink(_ texels: [UInt32], _ letter: Int32, _ uv: SIMD2<Float>, _ dx: SIMD2<Float>, _ dy: SIMD2<Float>) -> Float {
        let slot = SIMD2(Float(width), Float(height)), x = dx * slot, y = dy * slot, xx = x.x * x.x + x.y * x.y, yy = y.x * y.x + y.y * y.y
        guard uv.x.isFinite, uv.y.isFinite, xx.isFinite, yy.isFinite else { return 0 }
        let texel = max(xx, yy).squareRoot(), minor = max(1, min(xx, yy).squareRoot()), taps = max(1, Int(min(4, texel / minor) + 0.5))
        let detail = max(minor, texel / Float(taps)), lod = detail > 1 ? min(lastLevel, log2(detail)) : 0, level = Int(lod), part = lod - Float(level)
        let axis = xx > yy ? dx : dy, first = size(level), second = size(level + 1)
        var sum: Float = 0
        for tap in 0..<taps {
            let place = uv + axis * ((Float(tap) + 0.5) / Float(taps) - 0.5)
            let near = sample(texels, Int(letter), place, first)
            sum += part > 0 ? near + (sample(texels, Int(letter), place, second) - near) * part : near
        }
        let a = sum / Float(taps), sharp = min(1, max(0, (a - 0.45) * 1.6 / min(1, max(texel, 0.04)) + 0.5))
        return sharp + (min(1, a * 1.25) - sharp) * min(1, max(0, texel - 1.5))
    }

    func covers(_ uv: SIMD2<Float>, filter: Filter) -> Bool {
        guard uv.x.isFinite, uv.y.isFinite else { return false }
        var a = Self.sample(texels, 0, uv, Self.size(filter.level))
        if filter.mix > 0 { a += (Self.sample(texels, 0, uv, Self.size(filter.level + 1)) - a) * filter.mix }
        let sharp = ((a - 0.45) * filter.sharpness + 0.5).clamped(0...1)
        return sharp + (min(a * 1.25, 1) - sharp) * filter.fade >= 0.4
    }
}
