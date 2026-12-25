struct LoomAsepriteColor4 {
    var r: SIMD4<Float>
    var g: SIMD4<Float>
    var b: SIMD4<Float>

    @inline(__always)
    static func min4(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> SIMD4<Float> {
        a.replacing(with: b, where: b .< a)
    }

    @inline(__always)
    static func max4(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> SIMD4<Float> {
        a.replacing(with: b, where: b .> a)
    }

    @inline(__always)
    var luminosity: SIMD4<Float> { 0.3 * r + 0.59 * g + 0.11 * b }

    @inline(__always)
    var saturation: SIMD4<Float> { Self.max4(Self.max4(r, g), b) - Self.min4(Self.min4(r, g), b) }

    @inline(__always)
    func settingSaturation(_ value: SIMD4<Float>) -> LoomAsepriteColor4 {
        let low = Self.min4(Self.min4(r, g), b)
        let high = Self.max4(Self.max4(r, g), b)
        let range = high - low
        let mask = range .> 0
        let zero = SIMD4<Float>.zero
        let one = SIMD4<Float>(repeating: 1)
        let safeRange = range.replacing(with: one, where: .!mask)
        return LoomAsepriteColor4(
            r: ((r - low) * value / safeRange).replacing(with: zero, where: .!mask),
            g: ((g - low) * value / safeRange).replacing(with: zero, where: .!mask),
            b: ((b - low) * value / safeRange).replacing(with: zero, where: .!mask)
        )
    }

    @inline(__always)
    func settingLuminosity(_ value: SIMD4<Float>) -> LoomAsepriteColor4 {
        let shift = value - luminosity
        var r = r + shift, g = g + shift, b = b + shift
        let low = Self.min4(Self.min4(r, g), b)
        let high = Self.max4(Self.max4(r, g), b)
        let one = SIMD4<Float>(repeating: 1)
        let loMask = (low .< 0) .& (value .> low)
        let loDenom = (value - low).replacing(with: one, where: .!loMask)
        let loK = value / loDenom
        r.replace(with: value + (r - value) * loK, where: loMask)
        g.replace(with: value + (g - value) * loK, where: loMask)
        b.replace(with: value + (b - value) * loK, where: loMask)
        let hiMask = (high .> 1) .& (high .> value)
        let hiDenom = (high - value).replacing(with: one, where: .!hiMask)
        let hiK = (one - value) / hiDenom
        r.replace(with: value + (r - value) * hiK, where: hiMask)
        g.replace(with: value + (g - value) * hiK, where: hiMask)
        b.replace(with: value + (b - value) * hiK, where: hiMask)
        return LoomAsepriteColor4(r: r, g: g, b: b)
    }
}

enum LoomAsepriteBlendMode: Int {
    case normal = 0, multiply, screen, overlay, darken, lighten, colorDodge, colorBurn, hardLight, softLight
    case difference, exclusion, hue, saturation, color, luminosity, addition, subtract, divide

    init?(rawValue: Int, isGray: Bool) {
        guard let mode = LoomAsepriteBlendMode(rawValue: rawValue) else { return nil }
        self = isGray && Self.hue.rawValue ... Self.luminosity.rawValue ~= rawValue ? .normal : mode
    }

    @inline(__always)
    static func lit(backdrop b: SIMD4<Float>, source s: SIMD4<Float>) -> SIMD4<Float> {
        let one = SIMD4<Float>(repeating: 1)
        let lo = 2 * b * s
        let hi = one - 2 * (one - b) * (one - s)
        return hi.replacing(with: lo, where: s .<= 0.5)
    }

    @inline(__always)
    static func colorDodge(backdrop b: SIMD4<Float>, source s: SIMD4<Float>) -> SIMD4<Float> {
        let one = SIMD4<Float>(repeating: 1)
        let zero = SIMD4<Float>.zero
        let denom = (one - s).replacing(with: one, where: s .== 1)
        let ratio = b / denom
        var out = ratio.replacing(with: one, where: ratio .> one)
        out.replace(with: one, where: s .== 1)
        out.replace(with: zero, where: b .== 0)
        return out
    }

    @inline(__always)
    static func colorBurn(backdrop b: SIMD4<Float>, source s: SIMD4<Float>) -> SIMD4<Float> {
        let one = SIMD4<Float>(repeating: 1)
        let zero = SIMD4<Float>.zero
        let denom = s.replacing(with: one, where: s .== 0)
        let ratio = (one - b) / denom
        var out = one - ratio.replacing(with: one, where: ratio .> one)
        out.replace(with: zero, where: s .== 0)
        out.replace(with: one, where: b .== 1)
        return out
    }

    @inline(__always)
    static func softLight(backdrop b: SIMD4<Float>, source s: SIMD4<Float>) -> SIMD4<Float> {
        let one = SIMD4<Float>(repeating: 1)
        let poly = ((16 * b - 12) * b + 4) * b
        let d = b.squareRoot().replacing(with: poly, where: b .<= 0.25)
        let lo = b - (one - 2 * s) * b * (one - b)
        let hi = b + (2 * s - one) * (d - b)
        return hi.replacing(with: lo, where: s .<= 0.5)
    }

    @inline(__always)
    static func divide(backdrop b: SIMD4<Float>, source s: SIMD4<Float>) -> SIMD4<Float> {
        let one = SIMD4<Float>(repeating: 1)
        let zero = SIMD4<Float>.zero
        let denom = s.replacing(with: one, where: s .== 0)
        var out = b / denom
        out.replace(with: one, where: b .>= s)
        out.replace(with: zero, where: b .== 0)
        return out
    }
}

protocol BlendMixer {
    static var isNormal: Bool { get }
    static func mix(_ b: LoomAsepriteColor4, _ s: LoomAsepriteColor4) -> LoomAsepriteColor4
}

extension BlendMixer {
    @inline(__always) static var isNormal: Bool { false }
}

@inline(__always)
private func floats(_ value: SIMD4<UInt32>) -> SIMD4<Float> {
    let bits = value | 0x4B00_0000
    return SIMD4(Float(bitPattern: bits[0]), Float(bitPattern: bits[1]), Float(bitPattern: bits[2]), Float(bitPattern: bits[3])) - 0x1p23
}

extension LoomAsepriteColor4 {
    @inline(__always)
    init(_ colors: SIMD4<UInt32>) {
        self.init(r: floats((colors &>> 24) & 0xFF), g: floats((colors &>> 16) & 0xFF), b: floats((colors &>> 8) & 0xFF))
    }

    @inline(__always)
    var scaled: LoomAsepriteColor4 { LoomAsepriteColor4(r: r / 255, g: g / 255, b: b / 255) }
}

@inline(__always)
func blend<Mixer: BlendMixer>(_ color: SIMD4<UInt32>, over pixel: SIMD4<UInt32>, opacity: Float, mixer: Mixer.Type) -> SIMD4<UInt32> {
    let colorAlpha = floats(color & 0xFF)
    let sourceAlpha = colorAlpha * opacity / 255
    let backdropAlpha = floats(pixel & 0xFF) / 255
    let uncovered = 1 - sourceAlpha
    let alpha = sourceAlpha + backdropAlpha * uncovered
    let divisor = alpha.replacing(with: SIMD4(repeating: 1), where: alpha .== 0)
    let source = LoomAsepriteColor4(color), backdrop = LoomAsepriteColor4(pixel)
    let red: SIMD4<UInt32>, green: SIMD4<UInt32>, blue: SIMD4<UInt32>
    if Mixer.isNormal {
        red = bytes((source.r * sourceAlpha + backdrop.r * backdropAlpha * uncovered) / divisor)
        green = bytes((source.g * sourceAlpha + backdrop.g * backdropAlpha * uncovered) / divisor)
        blue = bytes((source.b * sourceAlpha + backdrop.b * backdropAlpha * uncovered) / divisor)
    } else {
        let own = source.scaled, behind = backdrop.scaled, mixed = Mixer.mix(behind, own)
        let ownShare = sourceAlpha * (1 - backdropAlpha) / divisor
        let mixedShare = sourceAlpha * backdropAlpha / divisor
        let behindShare = backdropAlpha * uncovered / divisor
        red = bytes(unit(own.r * ownShare + mixed.r * mixedShare + behind.r * behindShare) * 255)
        green = bytes(unit(own.g * ownShare + mixed.g * mixedShare + behind.g * behindShare) * 255)
        blue = bytes(unit(own.b * ownShare + mixed.b * mixedShare + behind.b * behindShare) * 255)
    }
    let blended = (red &<< 24) | (green &<< 16) | (blue &<< 8) | bytes(alpha * 255)
    return blended.replacing(with: pixel, where: colorAlpha .== 0)
}

@inline(__always)
private func unit(_ value: SIMD4<Float>) -> SIMD4<Float> {
    LoomAsepriteColor4.min4(SIMD4(repeating: 1), LoomAsepriteColor4.max4(.zero, value))
}

@inline(__always)
private func bytes(_ value: SIMD4<Float>) -> SIMD4<UInt32> {
    let shifted = value + 0.5, near = shifted + 0x1p23
    let whole = near.replacing(with: near - 1, where: near - 0x1p23 .> shifted)
    return SIMD4(whole[0].bitPattern, whole[1].bitPattern, whole[2].bitPattern, whole[3].bitPattern) & 0xFF
}

protocol ChannelMixer: BlendMixer {
    static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float>
}

extension ChannelMixer {
    @inline(__always)
    static func mix(_ b: LoomAsepriteColor4, _ s: LoomAsepriteColor4) -> LoomAsepriteColor4 {
        LoomAsepriteColor4(r: mixChannel(b.r, s.r), g: mixChannel(b.g, s.g), b: mixChannel(b.b, s.b))
    }
}

enum NormalMix: BlendMixer {
    @inline(__always) static var isNormal: Bool { true }
    @inline(__always) static func mix(_ b: LoomAsepriteColor4, _ s: LoomAsepriteColor4) -> LoomAsepriteColor4 { s }
}
enum MultiplyMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { b * s }
}
enum ScreenMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { b + s - b * s }
}
enum OverlayMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { LoomAsepriteBlendMode.lit(backdrop: s, source: b) }
}
enum DarkenMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { LoomAsepriteColor4.min4(b, s) }
}
enum LightenMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { LoomAsepriteColor4.max4(b, s) }
}
enum ColorDodgeMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { LoomAsepriteBlendMode.colorDodge(backdrop: b, source: s) }
}
enum ColorBurnMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { LoomAsepriteBlendMode.colorBurn(backdrop: b, source: s) }
}
enum HardLightMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { LoomAsepriteBlendMode.lit(backdrop: b, source: s) }
}
enum SoftLightMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { LoomAsepriteBlendMode.softLight(backdrop: b, source: s) }
}
enum DifferenceMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { LoomAsepriteColor4.max4(b - s, s - b) }
}
enum ExclusionMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { b + s - 2 * b * s }
}
enum AdditionMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { LoomAsepriteColor4.min4(SIMD4<Float>(repeating: 1), b + s) }
}
enum SubtractMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { LoomAsepriteColor4.max4(.zero, b - s) }
}
enum DivideMix: ChannelMixer {
    @inline(__always) static func mixChannel(_ b: SIMD4<Float>, _ s: SIMD4<Float>) -> SIMD4<Float> { LoomAsepriteBlendMode.divide(backdrop: b, source: s) }
}
enum HueMix: BlendMixer {
    @inline(__always) static func mix(_ b: LoomAsepriteColor4, _ s: LoomAsepriteColor4) -> LoomAsepriteColor4 { s.settingSaturation(b.saturation).settingLuminosity(b.luminosity) }
}
enum SaturationMix: BlendMixer {
    @inline(__always) static func mix(_ b: LoomAsepriteColor4, _ s: LoomAsepriteColor4) -> LoomAsepriteColor4 { b.settingSaturation(s.saturation).settingLuminosity(b.luminosity) }
}
enum ColorMix: BlendMixer {
    @inline(__always) static func mix(_ b: LoomAsepriteColor4, _ s: LoomAsepriteColor4) -> LoomAsepriteColor4 { s.settingLuminosity(b.luminosity) }
}
enum LuminosityMix: BlendMixer {
    @inline(__always) static func mix(_ b: LoomAsepriteColor4, _ s: LoomAsepriteColor4) -> LoomAsepriteColor4 { b.settingLuminosity(s.luminosity) }
}
