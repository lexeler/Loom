struct LoomAsepriteColor: Equatable {
    var r: Float
    var g: Float
    var b: Float

    var luminosity: Float { 0.3 * r + 0.59 * g + 0.11 * b }
    var saturation: Float { max(r, g, b) - min(r, g, b) }

    func settingSaturation(_ value: Float) -> LoomAsepriteColor {
        let low = min(r, g, b), high = max(r, g, b)
        let range = high - low
        guard range > 0 else { return LoomAsepriteColor(r: 0, g: 0, b: 0) }
        return LoomAsepriteColor(r: (r - low) * value / range, g: (g - low) * value / range, b: (b - low) * value / range)
    }

    func settingLuminosity(_ value: Float) -> LoomAsepriteColor {
        let shift = value - luminosity
        var r = r + shift, g = g + shift, b = b + shift
        let low = min(r, g, b), high = max(r, g, b)
        if low < 0, value > low {
            let k = value / (value - low)
            r = value + (r - value) * k
            g = value + (g - value) * k
            b = value + (b - value) * k
        }
        if high > 1, high > value {
            let k = (1 - value) / (high - value)
            r = value + (r - value) * k
            g = value + (g - value) * k
            b = value + (b - value) * k
        }
        return LoomAsepriteColor(r: r, g: g, b: b)
    }
}

enum LoomAsepriteBlendMode: Int {
    case normal = 0, multiply, screen, overlay, darken, lighten, colorDodge, colorBurn, hardLight, softLight
    case difference, exclusion, hue, saturation, color, luminosity, addition, subtract, divide

    init?(rawValue: Int, isGray: Bool) {
        guard let mode = LoomAsepriteBlendMode(rawValue: rawValue) else { return nil }
        self = isGray && Self.hue.rawValue ... Self.luminosity.rawValue ~= rawValue ? .normal : mode
    }

    func mix(backdrop: LoomAsepriteColor, source: LoomAsepriteColor) -> LoomAsepriteColor {
        switch self {
        case .hue:
            return source.settingSaturation(backdrop.saturation).settingLuminosity(backdrop.luminosity)
        case .saturation:
            return backdrop.settingSaturation(source.saturation).settingLuminosity(backdrop.luminosity)
        case .color:
            return source.settingLuminosity(backdrop.luminosity)
        case .luminosity:
            return backdrop.settingLuminosity(source.luminosity)
        default:
            return LoomAsepriteColor(r: channel(backdrop.r, source.r), g: channel(backdrop.g, source.g), b: channel(backdrop.b, source.b))
        }
    }

    private func channel(_ b: Float, _ s: Float) -> Float {
        switch self {
        case .normal: return s
        case .multiply: return b * s
        case .screen: return b + s - b * s
        case .overlay: return lit(backdrop: s, source: b)
        case .darken: return min(b, s)
        case .lighten: return max(b, s)
        case .colorDodge: return b == 0 ? 0 : (s == 1 ? 1 : min(1, b / (1 - s)))
        case .colorBurn: return b == 1 ? 1 : (s == 0 ? 0 : 1 - min(1, (1 - b) / s))
        case .hardLight: return lit(backdrop: b, source: s)
        case .softLight: return softLight(b, s)
        case .difference: return abs(b - s)
        case .exclusion: return b + s - 2 * b * s
        case .addition: return min(1, b + s)
        case .subtract: return max(0, b - s)
        case .divide: return b == 0 ? 0 : (b >= s ? 1 : b / s)
        default: return s
        }
    }

    private func lit(backdrop: Float, source: Float) -> Float {
        source <= 0.5 ? 2 * backdrop * source : 1 - 2 * (1 - backdrop) * (1 - source)
    }

    private func softLight(_ b: Float, _ s: Float) -> Float {
        let d: Float = b <= 0.25 ? ((16 * b - 12) * b + 4) * b : b.squareRoot()
        return s <= 0.5 ? b - (1 - 2 * s) * b * (1 - b) : b + (2 * s - 1) * (d - b)
    }
}
