import Foundation

public final class SceneSprite3D {
    struct Level {
        let width, height: Int
        let texels: [SIMD4<UInt8>]

        func reduced() -> Level {
            let w = max(1, width / 2), h = max(1, height / 2)
            var made: [SIMD4<UInt8>] = []
            made.reserveCapacity(w * h)
            for y in 0..<h {
                let rows = (y * height / h)..<((y + 1) * height / h)
                for x in 0..<w {
                    let columns = (x * width / w)..<((x + 1) * width / w)
                    let count = Int32(rows.count * columns.count)
                    var sum = SIMD4<Int32>(repeating: count / 2)
                    for row in rows {
                        for column in columns { sum &+= SIMD4(truncatingIfNeeded: texels[row * width + column]) }
                    }
                    made.append(SIMD4(truncatingIfNeeded: sum / count))
                }
            }
            return Level(width: w, height: h, texels: made)
        }

        @inline(__always)
        func sample(_ uv: SIMD2<Float>) -> F4 {
            let x = (uv.x * Float(width) - 0.5).clamped(0...Float(width - 1))
            let y = (uv.y * Float(height) - 0.5).clamped(0...Float(height - 1))
            let x0 = Int(x), y0 = Int(y), x1 = min(x0 + 1, width - 1), upper = y0 * width, lower = min(y0 + 1, height - 1) * width
            let across = x - Float(x0), down = y - Float(y0)
            let above = F4(whole: texels[upper + x0]) * (1 - across) + F4(whole: texels[upper + x1]) * across
            let below = F4(whole: texels[lower + x0]) * (1 - across) + F4(whole: texels[lower + x1]) * across
            return (above * (1 - down) + below * down) / 255
        }
    }

    let levels: [Level]

    public static func accepts(width: Int, height: Int) -> Bool {
        (1...2048).contains(width) && (1...2048).contains(height) && width * height <= 1_048_576
    }

    public init?(width: Int, height: Int, bgra: [UInt8]) {
        guard Self.accepts(width: width, height: height), bgra.count == width * height * 4 else { return nil }
        var image = Level(width: width, height: height, texels: (0..<width * height).map {
            SIMD4(bgra[$0 * 4 + 2], bgra[$0 * 4 + 1], bgra[$0 * 4], bgra[$0 * 4 + 3])
        })
        var levels = [image]
        while image.width > 1 || image.height > 1 {
            image = image.reduced()
            levels.append(image)
        }
        self.levels = levels
    }

    fileprivate func validSheet(_ extra: F4) -> Bool {
        extra.y >= 1 && extra.y <= 64 && extra.y.rounded() == extra.y &&
            extra.z >= 1 && extra.z <= 64 && extra.z.rounded() == extra.z
    }

    fileprivate func aligned(_ level: Int, _ extra: F4) -> Int {
        var index = min(max(0, level), levels.count - 1)
        while index > 0 {
            let x = extra.y == 1 || levels[0].width % (Int(extra.y) << index) == 0
            let y = extra.z == 1 || levels[0].height % (Int(extra.z) << index) == 0
            if x && y { break }
            index -= 1
        }
        return index
    }

    func level(dx: SIMD2<Float>, dy: SIMD2<Float>, extra: F4) -> Int {
        guard validSheet(extra), dx.x.isFinite, dx.y.isFinite, dy.x.isFinite, dy.y.isFinite else { return 0 }
        let size = SIMD2(Float(levels[0].width) / extra.y, Float(levels[0].height) / extra.z)
        let x = dx * size, y = dy * size
        let square = max((x * x).sum(), (y * y).sum())
        guard square > 1 else { return 0 }
        let lod = min(Float(levels.count - 1), log2(square) * 0.5)
        return aligned(Int(lod.rounded()), extra)
    }

    static func encoded(_ value: Float) -> Float {
        value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
    }

    func sample(_ uv: SIMD2<Float>, extra: F4, color: F4, level: Int = 0, linear: Bool = false) -> F4 {
        SpritePaint3D(self, extra: extra, color: color, level: level, linear: linear)?.color(uv) ?? .zero
    }
}

extension SIMD4<Float> {
    @inline(__always)
    init(whole color: SIMD4<UInt8>) {
        let bits = SIMD4<UInt32>(truncatingIfNeeded: color) | 0x4B00_0000
        self = SIMD4(Float(bitPattern: bits.x), Float(bitPattern: bits.y), Float(bitPattern: bits.z), Float(bitPattern: bits.w)) - 0x1p23
    }
}

struct SpritePaint3D {
    private let image: SceneSprite3D.Level
    private let sheet: SIMD2<Float>
    private let cell: SIMD2<Float>
    private let next: SIMD2<Float>
    private let share: Float
    private let tint: F4
    private let white: F4
    private let alpha: Float
    private let linear: Bool

    init?(_ sprite: SceneSprite3D, extra: F4, color: F4, level: Int, linear: Bool) {
        guard sprite.validSheet(extra), extra.x >= 0, extra.x < extra.y * extra.z,
              color.x.isFinite, color.y.isFinite, color.z.isFinite, color.w.isFinite, color.w > 0 else { return nil }
        func place(_ frame: Float) -> SIMD2<Float> {
            let row = (frame / extra.y).rounded(.down)
            return SIMD2(frame - row * extra.y, row)
        }
        let frame = extra.x.rounded(.down)
        image = sprite.levels[sprite.aligned(level, extra)]
        sheet = SIMD2(extra.y, extra.z)
        cell = place(frame)
        next = place(frame + 1 < extra.y * extra.z ? frame + 1 : 0)
        share = extra.x - frame
        tint = F4(max(0, color.x), max(0, color.y), max(0, color.z), 0)
        func shown(_ tint: Float) -> Float { linear || tint == 1 ? tint : SceneSprite3D.encoded(tint) }
        white = F4(shown(tint.x), shown(tint.y), shown(tint.z), 1)
        alpha = min(1, color.w)
        self.linear = linear
    }

    func color(_ uv: SIMD2<Float>) -> F4 {
        guard uv.x.isFinite, uv.y.isFinite else { return .zero }
        let place = SIMD2(uv.x.clamped(0...1), uv.y.clamped(0...1))
        var texel = image.sample((place + cell) / sheet)
        if share > 0 { texel = texel * (1 - share) + image.sample((place + next) / sheet) * share }
        guard texel.w > 0 else { return .zero }
        let alpha = min(1, texel.w * alpha), straight = texel / max(texel.w, 1e-4)
        if straight.x >= 1, straight.y >= 1, straight.z >= 1 {
            let color = white * alpha
            return F4(min(1, color.x), min(1, color.y), min(1, color.z), alpha)
        }
        func channel(_ c: Float, _ tint: Float) -> Float {
            let value = min(1, c)
            if !linear && tint == 1 { return value * alpha }
            let light = SceneLight3D.linear(value) * tint
            return min(1, (linear ? light : SceneSprite3D.encoded(light)) * alpha)
        }
        return F4(channel(straight.x, tint.x), channel(straight.y, tint.y), channel(straight.z, tint.z), alpha)
    }
}
