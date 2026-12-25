import Foundation
import LoomCore
import LoomSIMD

struct RasterSampler3D {
    typealias Quad = (color: RasterQuad3D, alpha: F4)

    private final class Page {
        let width, height: Int
        let texels: [SIMD4<UInt8>]

        init(_ width: Int, _ height: Int, _ texels: [SIMD4<UInt8>]) { (self.width, self.height, self.texels) = (width, height, texels) }
    }

    private static let reach: Float = 4_000_000

    private var levels: [Page]
    private let wrap: LoomShaderTextureSpec.Wrap
    private let isSharp: Bool
    private let decodes: Bool

    var isReduced: Bool { levels.count > 1 }
    var forOneLane: Self {
        var own = self
        own.levels = levels.map { Page($0.width, $0.height, $0.texels) }
        return own
    }

    init(_ sprite: SceneSprite3D, _ spec: LoomShaderTextureSpec, decodes: Bool) {
        levels = sprite.levels.prefix(spec.mipmapped ? sprite.levels.count : 1).map { Page($0.width, $0.height, $0.texels) }
        (wrap, isSharp, self.decodes) = (spec.wrap, spec.filter == .nearest, decodes)
    }

    init(_ texture: RasterTexture3D) {
        levels = [Page(texture.width, texture.height, texture.texels)]
        (wrap, isSharp, decodes) = (.repeat, false, true)
    }

    func sample(_ uv: SIMD2<Float>, across: SIMD2<Float> = .zero, down: SIMD2<Float> = .zero) -> F4 {
        guard uv.x.isFinite, uv.y.isFinite else { return .zero }
        guard isReduced else { return sample(uv, levels[0]) }
        let size = SIMD2(Float(levels[0].width), Float(levels[0].height)), x = across * size, y = down * size
        return sample(uv, lod: depth(max((x * x).sum(), (y * y).sum())))
    }

    func sample(_ uv: SIMD2<Float>, lod: Float) -> F4 {
        guard uv.x.isFinite, uv.y.isFinite else { return .zero }
        guard isReduced, lod > 0 else { return sample(uv, levels[0]) }
        let level = min(lod, Float(levels.count - 1)), whole = Int(level)
        let near = sample(uv, levels[whole])
        return level == Float(whole) ? near : near + (sample(uv, levels[whole + 1]) - near) * (level - Float(whole))
    }

    func sample(_ at: RasterPoint3D, across: RasterPoint3D, down: RasterPoint3D, seen: SIMDMask<SIMD4<Int32>>) -> Quad {
        guard !isSharp, wrap != .zero, Self.isClose(at, seen), let (whole, part) = depths(across, down, seen) else {
            return Self.gathered(seen) { sample(at[$0], across: across[$0], down: down[$0]) }
        }
        let near = sample(at, levels[whole], seen)
        guard any(part .> 0) else { return near }
        let next = sample(at, levels[whole + 1], seen)
        return (near.color + (next.color - near.color) * part, near.alpha + (next.alpha - near.alpha) * part)
    }

    private static func isClose(_ at: RasterPoint3D, _ seen: SIMDMask<SIMD4<Int32>>) -> Bool {
        let x: SIMDMask<SIMD4<Int32>> = (at.x .> -reach) .& (at.x .< reach), y: SIMDMask<SIMD4<Int32>> = (at.y .> -reach) .& (at.y .< reach)
        return !any(seen .& .!(x .& y))
    }

    @inline(__always)
    private static func gathered(_ seen: SIMDMask<SIMD4<Int32>>, _ texel: (Int) -> F4) -> Quad {
        var made: Quad = (RasterQuad3D(F4.zero), F4.zero)
        for i in 0..<4 where seen[i] {
            let own = texel(i)
            (made.color.x[i], made.color.y[i], made.color.z[i], made.alpha[i]) = (own.x, own.y, own.z, own.w)
        }
        return made
    }

    private func depth(_ spread: Float) -> Float { spread > 1 ? min(0.5 * log2(spread), Float(levels.count - 1)) : 0 }

    private func depths(_ across: RasterPoint3D, _ down: RasterPoint3D, _ seen: SIMDMask<SIMD4<Int32>>) -> (whole: Int, part: F4)? {
        var part = F4.zero, whole: Int?
        guard isReduced else { return (0, part) }
        let width = Float(levels[0].width), height = Float(levels[0].height)
        let x = RasterPoint3D(across.x * width, across.y * height), y = RasterPoint3D(down.x * width, down.y * height)
        let row: F4 = x.x * x.x + x.y * x.y, column: F4 = y.x * y.x + y.y * y.y, spread = row.replacing(with: column, where: column .>= row)
        guard any(seen .& (spread .> 1)) else { return (0, part) }
        for i in 0..<4 where seen[i] {
            let level = depth(spread[i]), own = Int(level)
            guard own == whole ?? own else { return nil }
            (whole, part[i]) = (own, level - Float(own))
        }
        return (whole ?? 0, part)
    }

    private func sample(_ at: RasterPoint3D, _ page: Page, _ seen: SIMDMask<SIMD4<Int32>>) -> Quad {
        let x = place(at.x, page.width), y = place(at.y, page.height), width = Int32(page.width)
        let top = y.first &* width, bottom = y.second &* width
        let first = top &+ x.first, second = top &+ x.second, third = bottom &+ x.first, fourth = bottom &+ x.second
        let decoded = RasterSpriteBrush3D.decoded
        @inline(__always)
        func color(_ texel: SIMD4<UInt8>) -> F4 {
            guard decodes else { return F4(Float(texel.x), Float(texel.y), Float(texel.z), Float(texel.w)) / 255 }
            return F4(decoded[Int(texel.x)], decoded[Int(texel.y)], decoded[Int(texel.z)], Float(texel.w) / 255)
        }
        return Self.gathered(seen) { i in
            let a = page.texels[Int(first[i])], b = page.texels[Int(second[i])], c = page.texels[Int(third[i])], d = page.texels[Int(fourth[i])]
            if !decodes, !any((a | b | c | d) .!= 0) { return .zero }
            let across = x.share[i], down = y.share[i]
            let upper = color(a) * (1 - across) + color(b) * across
            let lower = color(c) * (1 - across) + color(d) * across
            return upper * (1 - down) + lower * down
        }
    }

    private func place(_ part: F4, _ size: Int) -> (first: SIMD4<Int32>, second: SIMD4<Int32>, share: F4) {
        var folded = part.within(1)
        if wrap == .repeat {
            folded = part - part.wholeBelow
        } else if wrap == .mirror {
            let rest: F4 = part - 2 * (part / 2).wholeBelow
            folded = rest.replacing(with: 2 - rest, where: rest .> 1)
        }
        let at: F4 = folded * Float(size) - 0.5, left = at.wholeBelow, first = left.smallInteger, second = first &+ 1
        let last = Int32(size - 1), turns = wrap == .repeat
        return (first.replacing(with: turns ? last : 0, where: first .< 0), second.replacing(with: turns ? 0 : last, where: second .> last), at - left)
    }

    private func sample(_ uv: SIMD2<Float>, _ page: Page) -> F4 {
        let x = Self.place(uv.x, page.width, wrap), y = Self.place(uv.y, page.height, wrap)
        if isSharp { return texel(page, x.share < 0.5 ? x.first : x.second, y.share < 0.5 ? y.first : y.second) }
        let upper = texel(page, x.first, y.first) * (1 - x.share) + texel(page, x.second, y.first) * x.share
        let lower = texel(page, x.first, y.second) * (1 - x.share) + texel(page, x.second, y.second) * x.share
        return upper * (1 - y.share) + lower * y.share
    }

    private func texel(_ page: Page, _ x: Int, _ y: Int) -> F4 {
        guard x >= 0, y >= 0 else { return .zero }
        let texel = page.texels[y * page.width + x]
        return decodes ? SceneLight3D.color(texel) : F4(Float(texel.x), Float(texel.y), Float(texel.z), Float(texel.w)) / 255
    }

    static func place(_ part: Float, _ size: Int, _ wrap: LoomShaderTextureSpec.Wrap) -> (first: Int, second: Int, share: Float) {
        var folded = part
        switch wrap {
        case .clamp: folded = min(max(part, 0), 1)
        case .repeat: folded = part - part.rounded(.down)
        case .mirror:
            folded = part - 2 * (part / 2).rounded(.down)
            if folded > 1 { folded = 2 - folded }
        case .zero: folded = min(max(part, -1), 2)
        }
        let at = folded * Float(size) - 0.5, left = at.rounded(.down), first = Int(left), second = first + 1
        switch wrap {
        case .clamp, .mirror: return (max(first, 0), min(second, size - 1), at - left)
        case .repeat: return (first < 0 ? size - 1 : first, second < size ? second : 0, at - left)
        case .zero: return (first < size ? first : -1, second < size ? second : -1, at - left)
        }
    }
}
