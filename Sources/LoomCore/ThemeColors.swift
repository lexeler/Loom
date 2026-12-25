public struct LoomHSBColor: Equatable {
    public let hue: Double
    public let saturation: Double
    public let brightness: Double

    public init(hue: Double, saturation: Double, brightness: Double) {
        self.hue = hue
        self.saturation = saturation
        self.brightness = brightness
    }

    public init(red: Double, green: Double, blue: Double) {
        let high = max(red, green, blue), low = min(red, green, blue), delta = high - low
        guard delta > 0 else {
            self.init(hue: 0, saturation: 0, brightness: high)
            return
        }
        var hue: Double
        if high == red {
            hue = (green - blue) / delta
        } else if high == green {
            hue = (blue - red) / delta + 2
        } else {
            hue = (red - green) / delta + 4
        }
        hue /= 6
        if hue < 0 { hue += 1 }
        self.init(hue: hue, saturation: delta / high, brightness: high)
    }

    public var rgb: (red: Double, green: Double, blue: Double) {
        let turn = (hue - hue.rounded(.down)) * 6
        let f = turn - turn.rounded(.down)
        let v = brightness, s = saturation
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        switch Int(turn) % 6 {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }

    public func mixed(with other: LoomHSBColor, by fraction: Double) -> LoomHSBColor {
        var arc = other.hue - hue
        if arc > 0.5 { arc -= 1 }
        if arc < -0.5 { arc += 1 }
        return LoomHSBColor(hue: (hue + arc * fraction + 1).truncatingRemainder(dividingBy: 1),
                            saturation: saturation + (other.saturation - saturation) * fraction,
                            brightness: brightness + (other.brightness - brightness) * fraction)
    }
}

extension ColorRef {
    public static func shadedToken(_ token: String) -> (base: String, factor: Double)? {
        if token.hasSuffix(".darker") { return (String(token.dropLast(7)), 1 - shadeAmount) }
        if token.hasSuffix(".lighter") { return (String(token.dropLast(8)), 1 + shadeAmount) }
        return nil
    }

    public static func mixedHSBComponents(_ a: SIMD4<Double>, _ b: SIMD4<Double>, _ t: Double) -> SIMD4<Double> {
        let from = LoomHSBColor(red: a.x, green: a.y, blue: a.z), to = LoomHSBColor(red: b.x, green: b.y, blue: b.z)
        let mixed = from.mixed(with: to, by: t).rgb
        return SIMD4(mixed.red, mixed.green, mixed.blue, a.w + (b.w - a.w) * t)
    }

    public static func tokenOverrides(in layers: [Value?]) -> [(token: String, color: ColorRef)] {
        var overrides: [(token: String, color: ColorRef)] = []
        for case let .record(tokens)? in layers {
            for (token, value) in tokens {
                if let text = value.asString, let color = ColorRef(string: text) { overrides.append((token, color)) }
            }
        }
        return overrides
    }
}
