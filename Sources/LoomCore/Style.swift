import Foundation
import LoomGeometry

public enum ColorRef: Hashable {
    case token(String)
    case rgba(UInt32)
    indirect case themed(ColorRef, ColorRef)
    indirect case alpha(ColorRef, Double)
    indirect case shade(ColorRef, Double)
    indirect case mix(ColorRef, ColorRef, Double)
    indirect case mixColors(ColorRef, ColorRef, Double)
    indirect case mixHSB(ColorRef, ColorRef, Double)
    indirect case fixed(ColorRef, Double)

    public static let maxLength = 64
    public static let maxMixedLength = 160
    public static let shadeAmount = 0.15

    public init?(_ v: Value) {
        guard case let .string(s) = v else { return nil }
        self.init(string: s)
    }

    static func fits(_ s: String) -> Bool {
        s.utf8.count <= maxLength || (s.utf8.count <= maxMixedLength && (s.hasPrefix("mix") || s.contains("|mix")))
    }

    private static func packedHex(_ text: String) -> UInt32? {
        let count = text.utf8.count
        guard count == 9 || count == 7 || count == 4 else { return nil }
        var bytes = text.utf8.makeIterator()
        guard bytes.next() == UInt8(ascii: "#") else { return nil }
        var packed: UInt32 = 0
        while let byte = bytes.next() {
            let digit: UInt8
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = byte - UInt8(ascii: "0")
            case UInt8(ascii: "A")...UInt8(ascii: "F"): digit = byte - UInt8(ascii: "A") + 10
            case UInt8(ascii: "a")...UInt8(ascii: "f"): digit = byte - UInt8(ascii: "a") + 10
            default: return nil
            }
            packed = packed << 4 | UInt32(digit)
        }
        return count == 9 ? packed : opaque(packed, digits: count - 1)
    }

    private static func opaque(_ hex: UInt32, digits: Int) -> UInt32 {
        guard digits == 3 else { return hex << 8 | 0xff }
        let red = (hex >> 8) & 0xf, green = (hex >> 4) & 0xf, blue = hex & 0xf
        return (red * 17) << 24 | (green * 17) << 16 | (blue * 17) << 8 | 0xff
    }

    private static func isClear(_ text: String) -> Bool {
        text.utf8.count <= 5 && (text == "clear" || text == "none")
    }

    private static func number(_ text: Substring) -> Double? {
        var digits: UInt64 = 0, scale: UInt64 = 1, count = 0, dotted = false
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                digits = digits &* 10 &+ UInt64(byte - UInt8(ascii: "0"))
                if dotted { scale = scale &* 10 }
                count += 1
            case UInt8(ascii: ".") where count > 0 && !dotted: dotted = true
            default: return Double(text)
            }
        }
        guard count > 0, count <= 15, dotted == (scale > 1) else { return Double(text) }
        return Double(digits) / Double(scale)
    }

    private struct Marks: OptionSet {
        let rawValue: UInt8

        static let bar = Marks(rawValue: 1 << 0)
        static let bracket = Marks(rawValue: 1 << 1)
        static let plus = Marks(rawValue: 1 << 2)
        static let at = Marks(rawValue: 1 << 3)
        static let equals = Marks(rawValue: 1 << 4)
        static let star = Marks(rawValue: 1 << 5)
        static let hash = Marks(rawValue: 1 << 6)

        init(rawValue: UInt8) { self.rawValue = rawValue }

        init(of text: String) {
            var found: Marks = []
            for byte in text.utf8 {
                switch byte {
                case UInt8(ascii: "|"): found.insert(.bar)
                case UInt8(ascii: "("): found.insert(.bracket)
                case UInt8(ascii: "+"): found.insert(.plus)
                case UInt8(ascii: "@"): found.insert(.at)
                case UInt8(ascii: "="): found.insert(.equals)
                case UInt8(ascii: "*"): found.insert(.star)
                case UInt8(ascii: "#"): found.insert(.hash)
                default: break
                }
            }
            self = found
        }
    }

    public init?(string s: String) {
        if let packed = ColorRef.packedHex(s) {
            self = .rgba(packed)
            return
        }
        guard !s.isEmpty, !ColorRef.isClear(s), ColorRef.fits(s) else { return nil }
        let marks = Marks(of: s)
        if marks.isEmpty {
            self = .token(s)
            return
        }
        if marks.contains(.bar), let bar = s.utf8.firstIndex(of: UInt8(ascii: "|")) {
            let rest = s[s.utf8.index(after: bar)...]
            guard !rest.utf8.contains(UInt8(ascii: "|")), let light = ColorRef(side: s[..<bar], marks), let dark = ColorRef(side: rest, marks) else { return nil }
            self = .themed(light, dark)
            return
        }
        guard let side = ColorRef(side: Substring(s), marks) else { return nil }
        self = side
    }

    private init?(side: Substring, _ marks: Marks) {
        let hsb = marks.contains(.bracket) && side.hasPrefix("mixhsb(")
        if hsb || marks.contains(.bracket) && side.hasPrefix("mix(") {
            var arguments = side.dropFirst(hsb ? 7 : 4)
            func nextColor() -> ColorRef? {
                var depth = 0
                for index in arguments.utf8.indices {
                    switch arguments.utf8[index] {
                    case UInt8(ascii: "("): depth += 1
                    case UInt8(ascii: ")"):
                        guard depth > 0 else { return nil }
                        depth -= 1
                    case UInt8(ascii: ",") where depth == 0:
                        let part = arguments[..<index]
                        arguments = arguments[arguments.utf8.index(after: index)...]
                        return ColorRef(side: part, marks)
                    default: break
                    }
                }
                return nil
            }
            guard let from = nextColor(), let to = nextColor(), let close = arguments.utf8.firstIndex(of: UInt8(ascii: ")")),
                  let fraction = ColorRef.number(arguments[..<close]), fraction.isFinite else { return nil }
            let rest = arguments[arguments.utf8.index(after: close)...]
            let clamped = Swift.max(0, Swift.min(1, fraction))
            let mixed = hsb ? ColorRef.mixHSB(from, to, clamped) : ColorRef.mixColors(from, to, clamped)
            if rest.isEmpty {
                self = mixed
                return
            }
            guard rest.hasPrefix("@"), let made = ColorRef.faded(mixed, rest.dropFirst(), marks) else { return nil }
            self = made
            return
        }
        if marks.contains(.plus), let plus = side.utf8.firstIndex(of: UInt8(ascii: "+")) {
            let rest = side[side.utf8.index(after: plus)...]
            guard !rest.utf8.contains(UInt8(ascii: "+")), let tilde = rest.utf8.lastIndex(of: UInt8(ascii: "~")),
                  let a = ColorRef(operand: side[..<plus], marks), let b = ColorRef(operand: rest[..<tilde], marks),
                  !a.isMix, !b.isMix,
                  let t = ColorRef.number(rest[rest.utf8.index(after: tilde)...]), t.isFinite,
                  let mixed = ColorRef.mixed(a, b, t) else { return nil }
            self = mixed
            return
        }
        guard let operand = ColorRef(operand: side, marks) else { return nil }
        self = operand
    }

    private init?(operand: Substring, _ marks: Marks) {
        if marks.contains(.at), let at = operand.utf8.firstIndex(of: UInt8(ascii: "@")) {
            guard let base = ColorRef(shaded: operand[..<at], marks), let made = ColorRef.faded(base, operand[operand.utf8.index(after: at)...], marks) else { return nil }
            self = made
            return
        }
        guard let base = ColorRef(shaded: operand, marks) else { return nil }
        self = base
    }

    private init?(shaded: Substring, _ marks: Marks) {
        guard marks.contains(.star), let star = shaded.utf8.firstIndex(of: UInt8(ascii: "*")) else {
            guard let base = ColorRef(base: shaded, marks) else { return nil }
            self = base
            return
        }
        guard let base = ColorRef(base: shaded[..<star], marks), let k = ColorRef.number(shaded[shaded.utf8.index(after: star)...]),
              let made = ColorRef.shaded(base, k) else { return nil }
        self = made
    }

    var isMix: Bool {
        switch self {
        case .mix, .mixColors, .mixHSB: return true
        case let .alpha(base, _), let .fixed(base, _), let .shade(base, _): return base.isMix
        case let .themed(l, d): return l.isMix || d.isMix
        case .rgba, .token: return false
        }
    }

    public static func operand(_ v: Value) -> ColorRef? {
        guard case let .string(s) = v else { return nil }
        return ColorRef(string: s) ?? (isClear(s) ? .rgba(0) : nil)
    }

    public static func shaded(_ c: ColorRef, _ factor: Double) -> ColorRef? {
        guard factor.isFinite else { return nil }
        let k = Swift.max(0, Swift.min(4, factor))
        if k == 1 { return c }
        switch c {
        case let .rgba(v): return .rgba(scaledBrightness(v, k))
        case .token: return .shade(c, k)
        case let .shade(base, existing): return shaded(base, existing * k)
        case let .alpha(base, o): return shaded(base, k).map { withOpacity($0, o) }
        case let .fixed(base, o): return shaded(base, k).flatMap { withAlpha($0, o) }
        case let .themed(l, d):
            guard let light = shaded(l, k), let dark = shaded(d, k) else { return nil }
            return .themed(light, dark)
        case let .mix(a, b, t):
            guard let a = shaded(a, k), let b = shaded(b, k) else { return nil }
            return mixed(a, b, t)
        case let .mixColors(a, b, t):
            guard let a = shaded(a, k), let b = shaded(b, k) else { return nil }
            return .mixColors(a, b, t)
        case let .mixHSB(a, b, t):
            guard let a = shaded(a, k), let b = shaded(b, k) else { return nil }
            return .mixHSB(a, b, t)
        }
    }

    public static func mixed(_ a: ColorRef, _ b: ColorRef, _ amount: Double) -> ColorRef? {
        guard amount.isFinite else { return nil }
        let t = Swift.max(0, Swift.min(1, amount))
        switch (a, b) {
        case let (.themed(al, ad), .themed(bl, bd)):
            guard let light = mixed(al, bl, t), let dark = mixed(ad, bd, t) else { return nil }
            return .themed(light, dark)
        case let (.themed(al, ad), _):
            guard let light = mixed(al, b, t), let dark = mixed(ad, b, t) else { return nil }
            return .themed(light, dark)
        case let (_, .themed(bl, bd)):
            guard let light = mixed(a, bl, t), let dark = mixed(a, bd, t) else { return nil }
            return .themed(light, dark)
        default: break
        }
        if t == 0 { return a }
        if t == 1 { return b }
        if case let .rgba(x) = a, case let .rgba(y) = b { return .rgba(mixedRGBA(x, y, t)) }
        guard !a.isMix, !b.isMix else { return nil }
        return .mix(a, b, t)
    }

    public static func mixedComponents(_ a: [Double], _ b: [Double], _ t: Double) -> [Double] {
        let alpha = a[3] + (b[3] - a[3]) * t
        guard alpha > 0 else { return [0, 0, 0, 0] }
        func channel(_ i: Int) -> Double {
            let from: Double = a[i] * a[3]
            let to: Double = b[i] * b[3]
            return (from + (to - from) * t) / alpha
        }
        return [channel(0), channel(1), channel(2), alpha]
    }

    static func components(_ v: UInt32) -> [Double] {
        [Double(v >> 24), Double((v >> 16) & 0xff), Double((v >> 8) & 0xff), Double(v & 0xff)].map { $0 / 255 }
    }

    static func packed(_ c: [Double]) -> UInt32 {
        c.reduce(UInt32(0)) { $0 << 8 | UInt32((Swift.max(0, Swift.min(1, $1)) * 255).rounded()) }
    }

    @inline(__always)
    private static func packByte(_ v: Double) -> UInt32 {
        UInt32((Swift.max(0, Swift.min(1, v)) * 255).rounded())
    }

    static func mixedRGBA(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        let a3 = Double(a & 0xff) / 255
        let b3 = Double(b & 0xff) / 255
        let alpha = a3 + (b3 - a3) * t
        guard alpha > 0 else { return 0 }
        let a0 = Double(a >> 24) / 255, b0 = Double(b >> 24) / 255
        let a1 = Double((a >> 16) & 0xff) / 255, b1 = Double((b >> 16) & 0xff) / 255
        let a2 = Double((a >> 8) & 0xff) / 255, b2 = Double((b >> 8) & 0xff) / 255
        let r = (a0 * a3 + (b0 * b3 - a0 * a3) * t) / alpha
        let g = (a1 * a3 + (b1 * b3 - a1 * a3) * t) / alpha
        let bl = (a2 * a3 + (b2 * b3 - a2 * a3) * t) / alpha
        return (packByte(r) << 24) | (packByte(g) << 16) | (packByte(bl) << 8) | packByte(alpha)
    }

    public static func scaledBrightness(_ c: [Double], _ k: Double) -> [Double] {
        let value = Swift.max(c[0], c[1], c[2])
        guard value > 0 else { return c }
        let ratio = Swift.min(1, value * k) / value
        return [c[0] * ratio, c[1] * ratio, c[2] * ratio, c[3]]
    }

    static func scaledBrightness(_ v: UInt32, _ k: Double) -> UInt32 {
        let r = Double(v >> 24) / 255
        let g = Double((v >> 16) & 0xff) / 255
        let b = Double((v >> 8) & 0xff) / 255
        let value = Swift.max(r, g, b)
        guard value > 0 else { return v }
        let ratio = Swift.min(1, value * k) / value
        return (packByte(r * ratio) << 24) | (packByte(g * ratio) << 16) | (packByte(b * ratio) << 8) | (v & 0xff)
    }

    private init?(base: Substring, _ marks: Marks) {
        guard !base.isEmpty else { return nil }
        if marks.contains(.hash), base.hasPrefix("#") {
            let hex = base.dropFirst()
            guard let value = UInt32(hex, radix: 16) else { return nil }
            switch hex.count {
            case 3, 6: self = .rgba(ColorRef.opaque(value, digits: hex.count))
            case 8: self = .rgba(value)
            default: return nil
            }
        } else {
            self = .token(String(base))
        }
    }

    private static func faded(_ base: ColorRef, _ text: Substring, _ marks: Marks) -> ColorRef? {
        if marks.contains(.equals), text.hasPrefix("=") { return number(text.dropFirst()).flatMap { withAlpha(base, $0) } }
        guard let o = number(text), o.isFinite else { return nil }
        return withOpacity(base, o)
    }

    public static func withAlpha(_ c: ColorRef, _ alpha: Double) -> ColorRef? {
        guard alpha.isFinite else { return nil }
        let a = Swift.max(0, Swift.min(1, alpha))
        switch c {
        case let .rgba(v):
            let byte = a * 255
            return byte == byte.rounded() ? .rgba(v & 0xffffff00 | UInt32(byte)) : .fixed(c, a)
        case let .alpha(base, _), let .fixed(base, _): return withAlpha(base, a)
        case let .themed(l, d):
            guard let light = withAlpha(l, a), let dark = withAlpha(d, a) else { return nil }
            return .themed(light, dark)
        case .token, .shade, .mixColors, .mixHSB: return .fixed(c, a)
        case .mix: return nil
        }
    }

    public static func withOpacity(_ c: ColorRef, _ opacity: Double) -> ColorRef {
        let o = opacity.isFinite ? Swift.max(0, Swift.min(1, opacity)) : 1
        switch c {
        case let .rgba(v):
            let a = (Double(v & 0xff) * o).rounded()
            return .rgba(v & 0xffffff00 | UInt32(a))
        case let .alpha(base, existing): return o == 1 ? c : .alpha(base, existing * o)
        case let .fixed(base, existing): return o == 1 ? c : .fixed(base, existing * o)
        case let .themed(l, d): return .themed(withOpacity(l, o), withOpacity(d, o))
        case .token, .shade, .mixColors, .mixHSB: return o == 1 ? c : .alpha(c, o)
        case let .mix(a, b, t): return .mix(withOpacity(a, o), withOpacity(b, o), t)
        }
    }

    public static func mixedGenericRGB(_ from: ColorRef, _ to: ColorRef, _ fraction: Double, hsb: Bool = false) -> ColorRef {
        let f = fraction.isFinite ? Swift.max(0, Swift.min(1, fraction)) : 0
        switch (from, to) {
        case let (.themed(light, dark), _):
            let other = to
            if case let .themed(otherLight, otherDark) = other { return .themed(mixedGenericRGB(light, otherLight, f, hsb: hsb), mixedGenericRGB(dark, otherDark, f, hsb: hsb)) }
            return .themed(mixedGenericRGB(light, other, f, hsb: hsb), mixedGenericRGB(dark, other, f, hsb: hsb))
        case let (_, .themed(light, dark)): return .themed(mixedGenericRGB(from, light, f, hsb: hsb), mixedGenericRGB(from, dark, f, hsb: hsb))
        default: return f == 0 ? from : (f == 1 ? to : (hsb ? .mixHSB(from, to, f) : .mixColors(from, to, f)))
        }
    }

    public var string: String {
        switch self {
        case let .token(t): return t
        case let .rgba(v): return ColorRef.hex(v)
        case let .themed(l, d): return l.string + "|" + d.string
        case let .alpha(base, o): return base.string + "@" + ColorRef.format(o)
        case let .fixed(base, o): return base.string + "@=" + ColorRef.format(o)
        case let .shade(base, k): return base.string + "*" + ColorRef.format(k)
        case let .mix(a, b, t): return a.string + "+" + b.string + "~" + ColorRef.format(t)
        case let .mixColors(from, to, f): return "mix(" + from.string + "," + to.string + "," + ColorRef.format(f) + ")"
        case let .mixHSB(from, to, f): return "mixhsb(" + from.string + "," + to.string + "," + ColorRef.format(f) + ")"
        }
    }

    static func hex(_ v: UInt32) -> String {
        let digits = String(v, radix: 16)
        return "#" + String(repeating: "0", count: 8 - digits.utf8.count) + digits
    }

    static func format(_ o: Double) -> String {
        let r = (o * 10000).rounded() / 10000
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    public static func hsl(_ h: Double, _ s: Double, _ l: Double, _ a: Double = 1) -> UInt32 {
        func clamp(_ x: Double) -> Double { x.isFinite ? Swift.max(0, Swift.min(1, x)) : 0 }
        let hue = h.isFinite ? (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360 : 0
        let sat = clamp(s / 100), lig = clamp(l / 100)
        let q = lig < 0.5 ? lig * (1 + sat) : lig + sat - lig * sat
        let p = 2 * lig - q
        func channel(_ t0: Double) -> UInt32 {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            let v: Double
            if t < 1.0 / 6 { v = p + (q - p) * 6 * t } else if t < 0.5 { v = q } else if t < 2.0 / 3 { v = p + (q - p) * (2.0 / 3 - t) * 6 } else { v = p }
            return UInt32((clamp(v) * 255).rounded())
        }
        return channel(hue + 1.0 / 3) << 24 | channel(hue) << 16 | channel(hue - 1.0 / 3) << 8 | UInt32((clamp(a) * 255).rounded())
    }
}

public enum Align: UInt8 {
    case start, center, end, stretch

    init(_ v: Value, default d: Align) {
        self = Align.named(v.text) ?? d
    }

    package static func named(_ name: String) -> Align? {
        switch name {
        case "leading", "top", "start": return .start
        case "center", "middle": return .center
        case "trailing", "bottom", "end": return .end
        case "stretch", "fill": return .stretch
        default: return nil
        }
    }
}

public enum LoomFontFeatures {
    static let limit = 1024
    private static let lock = NSLock()
    private static var sets: [String] = [""]
    private static var index: [String: UInt16] = [:]

    public static func set(of v: Value) -> UInt16 {
        let tags: [String]
        switch v {
        case let .list(items): tags = items.compactMap { $0.asString }
        case let .string(text): tags = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        default: tags = []
        }
        var valid: [String] = []
        for tag in tags where isTag(tag) && !valid.contains(tag) { valid.append(tag) }
        guard !valid.isEmpty else { return 0 }
        let joined = valid.joined(separator: ",")
        lock.lock()
        defer { lock.unlock() }
        if let known = index[joined] { return known }
        guard sets.count < limit else { return 0 }
        let set = UInt16(sets.count)
        sets.append(joined)
        index[joined] = set
        return set
    }

    public static func tags(of set: UInt16) -> String? {
        guard set != 0 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return Int(set) < sets.count ? sets[Int(set)] : nil
    }

    static func isTag(_ tag: String) -> Bool {
        tag.utf8.count == 4 && tag.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x41...0x5a).contains($0) || (0x61...0x7a).contains($0) }
    }
}

public struct FontSpec: Hashable {
    public var style: String? = nil
    public var size: CGFloat? = nil
    public var featureSet: UInt16 = 0
    public var weight: String? = nil
    public var monospaced: Bool? = nil
    public var digits: Bool? = nil
    public var lineHeightBits: UInt16 = 0
    public var design: UInt8 = 0

    public init(style: String? = nil, size: CGFloat? = nil, weight: String? = nil, monospaced: Bool? = nil, digits: Bool? = nil, lineHeightBits: UInt16 = 0, design: UInt8 = 0, features: String? = nil) {
        self.style = style
        self.size = size
        self.weight = weight
        self.monospaced = monospaced
        self.digits = digits
        self.lineHeightBits = lineHeightBits
        self.design = design
        self.featureSet = features.map { LoomFontFeatures.set(of: .string($0)) } ?? 0
    }

    public func merged(with parent: FontSpec) -> FontSpec {
        var merged = FontSpec(style: style ?? parent.style, size: size ?? (style == nil ? parent.size : nil), weight: weight ?? (style == nil ? parent.weight : nil), monospaced: monospaced ?? parent.monospaced, digits: monospaced == nil ? digits ?? parent.digits : digits, lineHeightBits: lineHeightBits != 0 ? lineHeightBits : parent.lineHeightBits, design: design != 0 ? design : parent.design)
        merged.featureSet = featureSet != 0 ? featureSet : parent.featureSet
        return merged
    }

    public var features: String? { LoomFontFeatures.tags(of: featureSet) }

    public static let designNames = ["default", "rounded", "serif", "monospaced", "app"]

    public static func designCode(_ v: Value) -> UInt8 {
        guard case let .string(name) = v else { return 0 }
        if name == "mono" { return 4 }
        return designNames.firstIndex(of: name).map { UInt8($0 + 1) } ?? 0
    }

    public var designName: String? {
        design > 1 && Int(design) <= FontSpec.designNames.count ? FontSpec.designNames[Int(design) - 1] : nil
    }

    public var lineHeightMultiple: CGFloat? {
        get { lineHeightBits != 0 && lineHeightBits & 0x8000 == 0 ? CGFloat(lineHeightBits) / 1000 : nil }
        set { lineHeightBits = newValue.map { UInt16(max(1, min(32767, ($0 * 1000).rounded()))) } ?? 0 }
    }

    public var lineHeightPoints: CGFloat? {
        get { lineHeightBits & 0x8000 != 0 ? CGFloat(lineHeightBits & 0x7fff) / 16 : nil }
        set { lineHeightBits = newValue.map { 0x8000 | UInt16(max(1, min(32767, ($0 * 16).rounded()))) } ?? 0 }
    }

    public func lineHeight(pointSize: CGFloat) -> CGFloat? {
        if let m = lineHeightMultiple { return pointSize * m }
        return lineHeightPoints
    }
}

public struct Insets: Hashable {
    public var top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0
    public init(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }
    public var horizontal: CGFloat { leading + trailing }
    public var vertical: CGFloat { top + bottom }
}


protocol StyleValueBox: AnyObject, Hashable {
    associatedtype Payload: Hashable
    var v: Payload { get set }
    init()
    init(copy other: Self)
}

extension StyleValueBox {
    @inline(__always)
    static func == (a: Self, b: Self) -> Bool { a === b || a.v == b.v }
    @inline(__always)
    func hash(into h: inout Hasher) { h.combine(v) }
}

@inline(__always)
private func mutateStyleBox<Box: StyleValueBox>(_ box: inout Box?, _ body: (inout Box.Payload) -> Void) {
    if box != nil, isKnownUniquelyReferenced(&box), let existing = box {
        body(&existing.v)
        return
    }
    let fresh = box.map(Box.init(copy:)) ?? Box()
    body(&fresh.v)
    box = fresh
}

final class RareFxBox: StyleValueBox {
    var v: RareFx
    init() { self.v = RareFx() }
    init(copy other: RareFxBox) { self.v = other.v }
}
final class RareTextBox: StyleValueBox {
    var v: RareText
    init() { self.v = RareText() }
    init(copy other: RareTextBox) { self.v = other.v }
}
final class RareControlBox: StyleValueBox {
    var v: RareControl
    init() { self.v = RareControl() }
    init(copy other: RareControlBox) { self.v = other.v }
}
final class RareChartBox: StyleValueBox {
    var v: RareChart
    init() { self.v = RareChart() }
    init(copy other: RareChartBox) { self.v = other.v }
}
final class RareAccessBox: StyleValueBox {
    var v: RareAccess
    init() { self.v = RareAccess() }
    init(copy other: RareAccessBox) { self.v = other.v }
}
final class RareMotionBox: StyleValueBox {
    var v: RareMotion
    init() { self.v = RareMotion() }
    init(copy other: RareMotionBox) { self.v = other.v }
}
final class RareInteractBox: StyleValueBox {
    var v: RareInteract
    init() { self.v = RareInteract() }
    init(copy other: RareInteractBox) { self.v = other.v }
}
final class RareLayoutBox: StyleValueBox {
    var v: RareLayout
    init() { self.v = RareLayout() }
    init(copy other: RareLayoutBox) { self.v = other.v }
}
final class RareBox: StyleValueBox {
    var v: Rare
    init() { self.v = Rare() }
    init(copy other: RareBox) { self.v = other.v }
}

@usableFromInline struct Rare: Hashable {
    var tint: ColorRef? = nil
    var borderColor: ColorRef? = nil
    var borderWidth: CGFloat = 0
    var shadow: CGFloat = 0
    @usableFromInline var animation: Double = 0
    @usableFromInline var offsetX: CGFloat = 0
    @usableFromInline var offsetY: CGFloat = 0
    @usableFromInline var scale: CGFloat = 1
    @usableFromInline var scaleX: CGFloat = 1
    @usableFromInline var scaleY: CGFloat = 1
    @usableFromInline var rotation: CGFloat = 0
    var id: String = ""
    var pixelCenter: Bool = false
    var fractionalFrame: Bool = false
    var layoutDirection: UInt8 = 0
    var flipsForRightToLeft: Bool = false
    var roundCenter: Bool = false
    var roundCenterX: Bool = false
    var pixelShares: Bool = false
    var ceilShares: Bool = false
    var aboveNatives: Bool = false
    var aboveNativesInScroll: Bool = false
    var belowNatives: Bool = false
    var scrollIndicators: Bool = true
    var bendsBottom: Bool = false
    var yieldsToControls: Bool = false
    var declinesFocus: Bool = false
    var dragThreshold: CGFloat? = nil
    var longPressDelay: Double? = nil
    var onAppear: Int32? = nil
    var onDisappear: Int32? = nil
    var flightSource: String = ""
    var flightTarget: Value = .null
    var rowPin: Value = .null
    var scrollPath: Value = .null
    var onFlight: Int32? = nil
    var embedState: Value = .null
    var symbol: Value = .null
    var skipsTab: Bool = false
    var busy: Bool = false
    var hitThrough: Bool = false
    var roundHit: Bool = false
    var holdsFirst: Bool = false
    var linearGray: Bool = false
    var originalColors: Bool = false
    var greyTint: Bool = false
    var windowPointerPress: Bool = false
    var caretColor: ColorRef? = nil
    var morphRadius: Value = .null
    var alignsOverflow: Bool = false
    var stripWheel: Bool = false
    var stripPassesWheel: Bool = false
    var blocksPaging: Bool = false
    var swallowsScroll: Bool = false
    var controlled: Bool = false
    var hardEdges: Bool = false
    var hold: Bool = false
    var fx: RareFxBox? = nil
    var text: RareTextBox? = nil
    var control: RareControlBox? = nil
    var access: RareAccessBox? = nil
    var motion: RareMotionBox? = nil
    var interact: RareInteractBox? = nil
    var layout: RareLayoutBox? = nil
    @usableFromInline static let defaults = Rare()

    var hasPhysics: Bool {
        guard let f = fx else { return false }
        if case .null = f.v.body, case .null = f.v.physics, case .null = f.v.joint, case .null = f.v.panel3d, case .null = f.v.game { return false }
        return true
    }
}

@usableFromInline struct RareFx: Hashable {
    @usableFromInline var contentTransition: String = ""
    @usableFromInline var gradient: Value = .null
    @usableFromInline var shadowStyle: Value = .null
    @usableFromInline var blur: CGFloat = 0
    @usableFromInline var alphaMorphology: Value = .null
    @usableFromInline var pointerTransform: Value = .null
    @usableFromInline var rotation3D: Value = .null
    @usableFromInline var mask: Value = .null
    @usableFromInline var pathData: String = ""
    @usableFromInline var particles: Value = .null
    @usableFromInline var replicate: Value = .null
    @usableFromInline var transform: Value = .null
    @usableFromInline var anchor: Value = .null
    @usableFromInline var blend: String = ""
    @usableFromInline var sampling: String = ""
    @usableFromInline var backdrop: Value = .null
    @usableFromInline var stroke: Value = .null
    @usableFromInline var dash: Value = .null
    @usableFromInline var lineCap: String = ""
    @usableFromInline var lineJoin: String = ""
    @usableFromInline var fillRule: String = ""
    @usableFromInline var speed: CGFloat = 1
    @usableFromInline var timeOffset: CGFloat = 0
    @usableFromInline var beginTime: CGFloat = 0
    @usableFromInline var scrub: CGFloat? = nil
    @usableFromInline var maskContent: Bool = false
    @usableFromInline var preventsCapture: Bool = false
    @usableFromInline var hidesBackface: Bool = false
    @usableFromInline var cube: Value = .null
    @usableFromInline var vector: LoomVector? = nil
    @usableFromInline var rasterize: Value = .null
    @usableFromInline var shader: Value = .null
    @usableFromInline var physics: Value = .null
    @usableFromInline var body: Value = .null
    @usableFromInline var joint: Value = .null
    @usableFromInline var scene3d: Value = .null
    @usableFromInline var node3d: Value = .null
    @usableFromInline var panel3d: Value = .null
    @usableFromInline var game: Value = .null
    @usableFromInline var sound: Value = .null
    @usableFromInline var audio: Value = .null
    @usableFromInline var snapshotSource: Value = .null
    @usableFromInline static let defaults = RareFx()
}

@usableFromInline struct RareText: Hashable {
    @usableFromInline var placeholder: String = ""
    @usableFromInline var markdown: String = ""
    @usableFromInline var markdownInk: ColorRef? = nil
    @usableFromInline var markdownLink: String = ""
    @usableFromInline var markdownLinkInk: ColorRef? = nil
    @usableFromInline var placeholderLines: Int = 1
    @usableFromInline var strikethrough: Bool = false
    @usableFromInline var underline: Bool = false
    @usableFromInline var legacyStrike: Bool = false
    @usableFromInline var selectable: Bool = false
    @usableFromInline var selectWhole: Bool = false
    @usableFromInline var justify: String = ""
    @usableFromInline var secure: Bool = false
    @usableFromInline var limit: Int = 0
    @usableFromInline var secretField: String = ""
    @usableFromInline var secretText: String = ""
    @usableFromInline var secretFormat: String = ""
    @usableFromInline var allow: String = ""
    @usableFromInline var prefix: String = ""
    @usableFromInline var suffix: String = ""
    @usableFromInline var contentType: String = ""
    @usableFromInline var compact: Bool = false
    @usableFromInline var overlapping: Bool = false
    @usableFromInline var fit: Bool = false
    @usableFromInline var glassSize: String = ""
    @usableFromInline var spans: Value = .null
    @usableFromInline var contentMode: String = ""
    @usableFromInline var crossfade: Double = 0
    @usableFromInline var crossfadesHosted: Bool = false
    @usableFromInline var counter: String = ""
    @usableFromInline var counterCount: String? = nil
    @usableFromInline var counterKerned: Bool = false
    @usableFromInline var counterReversed: Bool = false
    @usableFromInline var roll: Value = .null
    @usableFromInline var alongPath: Value = .null
    @usableFromInline var truncation: UInt8 = 0
    @usableFromInline var firstLineIndent: CGFloat = 0
    @usableFromInline var kerning: CGFloat = 0
    @usableFromInline var glyphRange: Value = .null
    @usableFromInline var smoothFonts: Bool = false
    @usableFromInline var rich: Value = .null
    @usableFromInline static let defaults = RareText()
}

@usableFromInline struct RareControl: Hashable {
    @usableFromInline var minValue: Double = 0
    @usableFromInline var maxValue: Double = 1
    @usableFromInline var columns: Int = 2
    @usableFromInline var onChange: Int32? = nil
    @usableFromInline var onDrag: Int32? = nil
    @usableFromInline var onMove: Int32? = nil
    @usableFromInline var steps: Value = .null
    @usableFromInline var markers: Value = .null
    @usableFromInline var progress: Double? = nil
    @usableFromInline var progressUpdateID: Int? = nil
    @usableFromInline var finishRingFadeOnUpdate: Bool = false
    @usableFromInline var pager: Bool = false
    @usableFromInline var elastic: LoomElastic? = nil
    @usableFromInline var position: Double? = nil
    @usableFromInline var lineWidth: CGFloat? = nil
    @usableFromInline var twist: Bool = true
    @usableFromInline var clockwise: Bool = true
    @usableFromInline var vertical: Bool = false
    @usableFromInline var cancelIcon: String = ""
    @usableFromInline var iconOffset: CGPoint = .zero
    @usableFromInline var inset: CGFloat = 0
    @usableFromInline var cutout: Bool = false
    @usableFromInline var badge: CGRect? = nil
    @usableFromInline var animated: Bool = true
    @usableFromInline var force: Bool = false
    @usableFromInline var loading: Bool = false
    @usableFromInline var step: Double? = nil
    @usableFromInline var reveal: Value = .null
    @usableFromInline var loadMore: Value = .null
    @usableFromInline var scrollBinding: Int32? = nil
    @usableFromInline var geometryBinding: Int32? = nil
    @usableFromInline var menuPoint: Bool = false
    @usableFromInline var tapPoint: Bool = false
    @usableFromInline var hoverPoint: Bool = false
    @usableFromInline var onReveal: Int32? = nil
    @usableFromInline var checkmark: String = ""
    @usableFromInline var offTint: ColorRef? = nil
    @usableFromInline var disabledTint: ColorRef? = nil
    @usableFromInline var blobs: Value = .null
    @usableFromInline var gridMode: Bool = false
    @usableFromInline var rowSpacing: CGFloat? = nil
    @usableFromInline var minCellWidth: CGFloat = 0
    @usableFromInline var cellHeight: CGFloat = 0
    @usableFromInline var glassWave: Value = .null
    @usableFromInline var glassGroup: CGFloat = -1
    @usableFromInline var linear: Value = .null
    @usableFromInline var playback: Value = .null
    @usableFromInline var knob: CGFloat? = nil
    @usableFromInline var origin: Double? = nil
    var chart: RareChartBox?

    @usableFromInline static let defaults = RareControl()
}

@usableFromInline struct RareChart: Hashable {
    @usableFromInline var chartType: String = "line"
    @usableFromInline var series: Value = .null
    @usableFromInline var axisX: Value = .null
    @usableFromInline var chartRange: Value = .null
    @usableFromInline var chartVisible: Value = .null
    @usableFromInline var chartOptions: Value = .null
    @usableFromInline var chartRangeBinding: Int32? = nil
    @usableFromInline var chartVisibleBinding: Int32? = nil
    @usableFromInline var onZoom: Int32? = nil
    @usableFromInline var onZoomOut: Int32? = nil
    @usableFromInline static let defaults = RareChart()
}

@usableFromInline struct RareAccess: Hashable {
    @usableFromInline var accessibilityLabel: String = ""
    @usableFromInline var accessibilityRole: String = ""
    @usableFromInline var accessibilityValue: Value = .null
    @usableFromInline var accessibilityHelp: String = ""
    @usableFromInline var accessibilitySelected: Bool? = nil
    @usableFromInline var accessibilityAction: String = ""
    @usableFromInline var accessibilityActions: [String] = []
    @usableFromInline var onAccessibilityAction: Int32? = nil
    @usableFromInline var onAccessibilityPress: Int32? = nil
    @usableFromInline var onAccessibilityAdjust: Int32? = nil
    @usableFromInline var accessibilityUnclippedFrame = false
    @usableFromInline static let defaults = RareAccess()
}

@usableFromInline struct RareMotion: Hashable {
    @usableFromInline var colorCurve: LoomCurve? = nil
    @usableFromInline var animationCurve: LoomCurve? = nil
    @usableFromInline var animationAppear: String = ""
    @usableFromInline var keyframes: LoomKeyframes? = nil
    @usableFromInline var matchedGeometry: String = ""
    @usableFromInline var transition: String = ""
    @usableFromInline var zIndex: Double = 0
    @usableFromInline static let defaults = RareMotion()
}

@usableFromInline struct RareInteract: Hashable {
    @usableFromInline var onMenu: Int32? = nil
    @usableFromInline var onLink: Int32? = nil
    @usableFromInline var pressColor: ColorRef? = nil
    @usableFromInline var tapOnPress: Bool = false
    @usableFromInline var moveDisabled: Bool = false
    @usableFromInline var pressScale: CGFloat = 1
    @usableFromInline var hoverColor: ColorRef? = nil
    @usableFromInline var ripple: ColorRef? = nil
    @usableFromInline var pressOpacity: CGFloat = 0.6
    @usableFromInline var onLongPress: Int32? = nil
    @usableFromInline var onSwipe: Int32? = nil
    @usableFromInline var onHover: Int32? = nil
    @usableFromInline var onRemove: Int32? = nil
    @usableFromInline var onScrub: Int32? = nil
    @usableFromInline var onPage: Int32? = nil
    @usableFromInline var hoverImage: String = ""
    @usableFromInline var pressImage: String = ""
    @usableFromInline var hoverTint: ColorRef? = nil
    @usableFromInline var pressTint: ColorRef? = nil
    @usableFromInline var cursor: String = ""
    @usableFromInline var tooltip: String = ""
    @usableFromInline var onDrop: Int32? = nil
    @usableFromInline var onDropHover: Int32? = nil
    @usableFromInline var onFocus: Int32? = nil
    @usableFromInline var dropKinds: UInt8 = DropKinds.all
    @usableFromInline var onDoubleTap: Int32? = nil
    @usableFromInline var onTextAction: Int32? = nil
    @usableFromInline var onMagnify: Int32? = nil
    @usableFromInline var onRotate: Int32? = nil
    @usableFromInline var onPress: Int32? = nil
    @usableFromInline var onScroll: Int32? = nil
    @usableFromInline var onLook: Int32? = nil
    @usableFromInline static let defaults = RareInteract()
}

@usableFromInline struct RareLayout: Hashable {
    @usableFromInline var aspect: CGFloat? = nil
    @usableFromInline var priority: CGFloat = 0
    @usableFromInline var minWidth: CGFloat? = nil
    @usableFromInline var minHeight: CGFloat? = nil
    @usableFromInline var margin: Insets? = nil
    @usableFromInline var widthPercent: CGFloat? = nil
    @usableFromInline var heightPercent: CGFloat? = nil
    @usableFromInline var corners: Value = .null
    @usableFromInline var borderSides: Value = .null
    @usableFromInline var alignSelf: Value = .null
    @usableFromInline var contentInsets: Value = .null
    @usableFromInline var scrollerInsets: Value = .null
    @usableFromInline static let defaults = RareLayout()
}

public struct Style: Hashable {
    var rare: RareBox? = nil

    private mutating func mutateRare(_ f: (inout Rare) -> Void) {
        mutateStyleBox(&rare, f)
    }
    @inline(__always)
    private mutating func mutateBox<Box: StyleValueBox>(_ part: WritableKeyPath<Rare, Box?>, _ f: (inout Box.Payload) -> Void) {
        var box: Box?
        mutateRare { swap(&box, &$0[keyPath: part]) }
        mutateStyleBox(&box, f)
        mutateRare { swap(&box, &$0[keyPath: part]) }
    }
    private mutating func mutateFx(_ f: (inout RareFx) -> Void) {
        mutateBox(\.fx, f)
    }
    private mutating func mutateText(_ f: (inout RareText) -> Void) {
        mutateBox(\.text, f)
    }
    private mutating func mutateControl(_ f: (inout RareControl) -> Void) {
        mutateBox(\.control, f)
    }
    private mutating func mutateAccess(_ f: (inout RareAccess) -> Void) {
        mutateBox(\.access, f)
    }
    private mutating func mutateMotion(_ f: (inout RareMotion) -> Void) {
        mutateBox(\.motion, f)
    }
    private mutating func mutateInteract(_ f: (inout RareInteract) -> Void) {
        mutateBox(\.interact, f)
    }
    private mutating func mutateLayout(_ f: (inout RareLayout) -> Void) {
        mutateBox(\.layout, f)
    }
    private mutating func mutateChart(_ f: (inout RareChart) -> Void) {
        var chart: RareChartBox?
        mutateControl { swap(&chart, &$0.chart) }
        mutateStyleBox(&chart, f)
        mutateControl { swap(&chart, &$0.chart) }
    }

    public var tint: ColorRef? {
        get { rare?.v.tint ?? nil }
        set { mutateRare { $0.tint = newValue } }
    }
    public var borderColor: ColorRef? {
        get { rare?.v.borderColor ?? nil }
        set { mutateRare { $0.borderColor = newValue } }
    }
    public var borderWidth: CGFloat {
        get { rare?.v.borderWidth ?? 0 }
        set { mutateRare { $0.borderWidth = newValue } }
    }
    public var shadow: CGFloat {
        get { rare?.v.shadow ?? 0 }
        set { mutateRare { $0.shadow = newValue } }
    }
    public var minValue: Double {
        get { rare?.v.control?.v.minValue ?? 0 }
        set { mutateControl { $0.minValue = newValue } }
    }
    public var maxValue: Double {
        get { rare?.v.control?.v.maxValue ?? 1 }
        set { mutateControl { $0.maxValue = newValue } }
    }
    public var placeholder: String {
        get { rare?.v.text?.v.placeholder ?? "" }
        set { mutateText { $0.placeholder = newValue } }
    }
    public var columns: Int {
        get { rare?.v.control?.v.columns ?? 2 }
        set { mutateControl { $0.columns = newValue } }
    }
    public var onChange: Int32? {
        get { rare?.v.control?.v.onChange ?? nil }
        set { mutateControl { $0.onChange = newValue } }
    }
    public var onMenu: Int32? {
        get { rare?.v.interact?.v.onMenu ?? nil }
        set { mutateInteract { $0.onMenu = newValue } }
    }
    public var onLink: Int32? {
        get { rare?.v.interact?.v.onLink ?? nil }
        set { mutateInteract { $0.onLink = newValue } }
    }
    public var markdown: String {
        get { rare?.v.text?.v.markdown ?? "" }
        set { mutateText { $0.markdown = newValue } }
    }
    public var spans: Value {
        get { rare?.v.text?.v.spans ?? .null }
        set { mutateText { $0.spans = newValue } }
    }
    public var rich: Value {
        get { rare?.v.text?.v.rich ?? .null }
        set { mutateText { $0.rich = newValue } }
    }
    public var contentMode: String {
        get { rare?.v.text?.v.contentMode ?? "" }
        set { mutateText { $0.contentMode = newValue } }
    }
    public var crossfade: Double {
        get { rare?.v.text?.v.crossfade ?? 0 }
        set { mutateText { $0.crossfade = newValue } }
    }
    public var crossfadesHosted: Bool {
        get { rare?.v.text?.v.crossfadesHosted ?? false }
        set { mutateText { $0.crossfadesHosted = newValue } }
    }
    public var counter: String {
        get { rare?.v.text?.v.counter ?? "" }
        set { mutateText { $0.counter = newValue } }
    }
    public var counterCount: String? {
        get { rare?.v.text?.v.counterCount }
        set { mutateText { $0.counterCount = newValue } }
    }
    public var counterKerned: Bool {
        get { rare?.v.text?.v.counterKerned ?? false }
        set { mutateText { $0.counterKerned = newValue } }
    }
    public var counterReversed: Bool {
        get { rare?.v.text?.v.counterReversed ?? false }
        set { mutateText { $0.counterReversed = newValue } }
    }
    public var roll: Value {
        get { rare?.v.text?.v.roll ?? .null }
        set { mutateText { $0.roll = newValue } }
    }
    public var alongPath: Value {
        get { rare?.v.text?.v.alongPath ?? .null }
        set { mutateText { $0.alongPath = newValue } }
    }
    public var markdownInk: ColorRef? {
        get { rare?.v.text?.v.markdownInk ?? nil }
        set { mutateText { $0.markdownInk = newValue } }
    }
    public var markdownLink: String {
        get { rare?.v.text?.v.markdownLink ?? "" }
        set { mutateText { $0.markdownLink = newValue } }
    }
    public var markdownLinkInk: ColorRef? {
        get { rare?.v.text?.v.markdownLinkInk ?? nil }
        set { mutateText { $0.markdownLinkInk = newValue } }
    }
    public var animation: Double {
        get { rare?.v.animation ?? 0 }
        set { mutateRare { $0.animation = newValue } }
    }
    public var offsetX: CGFloat {
        get { rare?.v.offsetX ?? 0 }
        set { mutateRare { $0.offsetX = newValue } }
    }
    public var offsetY: CGFloat {
        get { rare?.v.offsetY ?? 0 }
        set { mutateRare { $0.offsetY = newValue } }
    }
    public var scale: CGFloat {
        get { rare?.v.scale ?? 1 }
        set { mutateRare { $0.scale = newValue } }
    }
    public var scaleX: CGFloat {
        get { rare?.v.scaleX ?? 1 }
        set { mutateRare { $0.scaleX = newValue } }
    }
    public var scaleY: CGFloat {
        get { rare?.v.scaleY ?? 1 }
        set { mutateRare { $0.scaleY = newValue } }
    }
    public var colorCurve: LoomCurve? {
        get { rare?.v.motion?.v.colorCurve ?? nil }
        set { mutateMotion { $0.colorCurve = newValue } }
    }
    public var contentTransition: String {
        get { rare?.v.fx?.v.contentTransition ?? "" }
        set { mutateFx { $0.contentTransition = newValue } }
    }

    public var pushesContent: Bool {
        guard let f = rare?.v.fx, !f.v.contentTransition.isEmpty else { return false }
        return f.v.contentTransition.hasPrefix("push")
    }

    public var drawsInFrame: Bool {
        guard let b = rare else { return true }
        if b.v.offsetX != 0 || b.v.offsetY != 0 || b.v.scale != 1 || b.v.scaleX != 1 || b.v.scaleY != 1 || b.v.rotation != 0 || b.v.animation != 0 { return false }
        if let f = b.v.fx {
            func null(_ v: Value) -> Bool {
                if case .null = v { return true }
                return false
            }
            if f.v.maskContent || f.v.preventsCapture || f.v.hidesBackface || f.v.cube != .null || !null(f.v.transform) || !null(f.v.alphaMorphology) || !null(f.v.pointerTransform) || !null(f.v.rotation3D) || !null(f.v.mask) || !null(f.v.physics) || !null(f.v.body) || !null(f.v.game) || !null(f.v.shader) || !null(f.v.particles) || !null(f.v.replicate) { return false }
        }
        if let m = b.v.motion, m.v.keyframes != nil || !m.v.matchedGeometry.isEmpty || (!m.v.transition.isEmpty && m.v.transition != "none") { return false }
        return true
    }

    public var placeholderLines: Int {
        get { rare?.v.text?.v.placeholderLines ?? 1 }
        set { mutateText { $0.placeholderLines = newValue } }
    }
    public var rotation: CGFloat {
        get { rare?.v.rotation ?? 0 }
        set { mutateRare { $0.rotation = newValue } }
    }
    public var id: String {
        get { rare?.v.id ?? "" }
        set { mutateRare { $0.id = newValue } }
    }
    public var accessibilityLabel: String {
        get { rare?.v.access?.v.accessibilityLabel ?? "" }
        set { mutateAccess { $0.accessibilityLabel = newValue } }
    }
    public var accessibilityRole: String {
        get { rare?.v.access?.v.accessibilityRole ?? "" }
        set { mutateAccess { $0.accessibilityRole = newValue } }
    }
    public var accessibilityValue: Value {
        get { rare?.v.access?.v.accessibilityValue ?? .null }
        set { mutateAccess { $0.accessibilityValue = newValue } }
    }
    public var accessibilityHelp: String {
        get { rare?.v.access?.v.accessibilityHelp ?? "" }
        set { mutateAccess { $0.accessibilityHelp = newValue } }
    }
    public var accessibilityUnclippedFrame: Bool {
        get { rare?.v.access?.v.accessibilityUnclippedFrame ?? false }
        set { mutateAccess { $0.accessibilityUnclippedFrame = newValue } }
    }
    public var accessibilitySelected: Bool? {
        get { rare?.v.access?.v.accessibilitySelected }
        set { mutateAccess { $0.accessibilitySelected = newValue } }
    }
    public var animationCurve: LoomCurve? {
        get { rare?.v.motion?.v.animationCurve ?? nil }
        set { mutateMotion { $0.animationCurve = newValue } }
    }
    public var animationAppear: String {
        get { rare?.v.motion?.v.animationAppear ?? "" }
        set { mutateMotion { $0.animationAppear = newValue } }
    }
    var hasKeyframes: Bool { rare?.v.motion?.v.keyframes != nil }
    var hasColorCurve: Bool { rare?.v.motion?.v.colorCurve != nil }
    public var keyframes: LoomKeyframes? {
        get { rare?.v.motion?.v.keyframes ?? nil }
        set { mutateMotion { $0.keyframes = newValue } }
    }
    public var matchedGeometry: String {
        get { rare?.v.motion?.v.matchedGeometry ?? "" }
        set { mutateMotion { $0.matchedGeometry = newValue } }
    }
    public var onDrag: Int32? {
        get { rare?.v.control?.v.onDrag ?? nil }
        set { mutateControl { $0.onDrag = newValue } }
    }
    public var firstLineIndent: CGFloat {
        get { rare?.v.text?.v.firstLineIndent ?? 0 }
        set { mutateText { $0.firstLineIndent = newValue } }
    }
    public var kerning: CGFloat {
        get { rare?.v.text?.v.kerning ?? 0 }
        set { mutateText { $0.kerning = newValue } }
    }
    public var glyphRange: Value {
        get { rare?.v.text?.v.glyphRange ?? .null }
        set { mutateText { $0.glyphRange = newValue } }
    }
    public var truncation: UInt8 {
        get { rare?.v.text?.v.truncation ?? 0 }
        set { mutateText { $0.truncation = newValue } }
    }
    public var checkmark: String {
        get { rare?.v.control?.v.checkmark ?? "" }
        set { mutateControl { $0.checkmark = newValue } }
    }
    public var hardEdges: Bool {
        get { rare?.v.hardEdges ?? false }
        set { mutateRare { $0.hardEdges = newValue } }
    }
    public var hold: Bool {
        get { rare?.v.hold ?? false }
        set { mutateRare { $0.hold = newValue } }
    }
    public var smoothFonts: Bool {
        get { rare?.v.text?.v.smoothFonts ?? false }
        set { mutateText { $0.smoothFonts = newValue } }
    }
    public var gridMode: Bool {
        get { rare?.v.control?.v.gridMode ?? false }
        set { if !newValue && rare?.v.control == nil { return }; mutateControl { $0.gridMode = newValue } }
    }
    public var rowSpacing: CGFloat? {
        get { rare?.v.control?.v.rowSpacing }
        set { if newValue == nil && rare?.v.control == nil { return }; mutateControl { $0.rowSpacing = newValue } }
    }
    public var minCellWidth: CGFloat {
        get { rare?.v.control?.v.minCellWidth ?? 0 }
        set { if newValue == 0 && rare?.v.control == nil { return }; mutateControl { $0.minCellWidth = newValue } }
    }
    public var cellHeight: CGFloat {
        get { rare?.v.control?.v.cellHeight ?? 0 }
        set { if newValue == 0 && rare?.v.control == nil { return }; mutateControl { $0.cellHeight = newValue } }
    }
    public var glassWave: Value {
        get { rare?.v.control?.v.glassWave ?? .null }
        set { if newValue == .null && rare?.v.control == nil { return }; mutateControl { $0.glassWave = newValue } }
    }
    public var glassGroup: CGFloat {
        get { rare?.v.control?.v.glassGroup ?? -1 }
        set { if newValue < 0 && rare?.v.control == nil { return }; mutateControl { $0.glassGroup = newValue } }
    }
    public var blobs: Value {
        get { rare?.v.control?.v.blobs ?? .null }
        set { mutateControl { $0.blobs = newValue } }
    }
    public var linear: Value {
        get { rare?.v.control?.v.linear ?? .null }
        set { mutateControl { $0.linear = newValue } }
    }
    public var playback: Value {
        get { rare?.v.control?.v.playback ?? .null }
        set { mutateControl { $0.playback = newValue } }
    }
    public var offTint: ColorRef? {
        get { rare?.v.control?.v.offTint ?? nil }
        set { mutateControl { $0.offTint = newValue } }
    }
    public var disabledTint: ColorRef? {
        get { rare?.v.control?.v.disabledTint ?? nil }
        set { mutateControl { $0.disabledTint = newValue } }
    }
    public var reveal: Value {
        get { rare?.v.control?.v.reveal ?? .null }
        set { mutateControl { $0.reveal = newValue } }
    }
    public var loadMore: Value {
        get { rare?.v.control?.v.loadMore ?? .null }
        set { mutateControl { $0.loadMore = newValue } }
    }
    public var scrollBinding: Int32? {
        get { rare?.v.control?.v.scrollBinding }
        set { mutateControl { $0.scrollBinding = newValue } }
    }
    public var geometryBinding: Int32? {
        get { rare?.v.control?.v.geometryBinding }
        set { mutateControl { $0.geometryBinding = newValue } }
    }
    public var menuPoint: Bool {
        get { rare?.v.control?.v.menuPoint ?? false }
        set { mutateControl { $0.menuPoint = newValue } }
    }
    public var tapPoint: Bool {
        get { rare?.v.control?.v.tapPoint ?? false }
        set { mutateControl { $0.tapPoint = newValue } }
    }
    public var hoverPoint: Bool {
        get { rare?.v.control?.v.hoverPoint ?? false }
        set { mutateControl { $0.hoverPoint = newValue } }
    }
    public var onReveal: Int32? {
        get { rare?.v.control?.v.onReveal }
        set { mutateControl { $0.onReveal = newValue } }
    }
    public var onMove: Int32? {
        get { rare?.v.control?.v.onMove ?? nil }
        set { mutateControl { $0.onMove = newValue } }
    }
    public var transition: String {
        get { rare?.v.motion?.v.transition ?? "" }
        set { mutateMotion { $0.transition = newValue } }
    }
    public var zIndex: Double {
        get { rare?.v.motion?.v.zIndex ?? 0 }
        set { mutateMotion { $0.zIndex = newValue } }
    }
    public var aspect: CGFloat? {
        get { rare?.v.layout?.v.aspect ?? nil }
        set { mutateLayout { $0.aspect = newValue } }
    }
    public var strikethrough: Bool {
        get { rare?.v.text?.v.strikethrough ?? false }
        set { mutateText { $0.strikethrough = newValue } }
    }
    public var underline: Bool {
        get { rare?.v.text?.v.underline ?? false }
        set { mutateText { $0.underline = newValue } }
    }
    public var legacyStrike: Bool {
        get { rare?.v.text?.v.legacyStrike ?? false }
        set { if !newValue && rare?.v.text == nil { return }; mutateText { $0.legacyStrike = newValue } }
    }
    public var selectable: Bool {
        get { rare?.v.text?.v.selectable ?? false }
        set { mutateText { $0.selectable = newValue } }
    }
    public var selectWhole: Bool {
        get { rare?.v.text?.v.selectWhole ?? false }
        set { mutateText { $0.selectWhole = newValue } }
    }
    public var priority: CGFloat {
        get { rare?.v.layout?.v.priority ?? 0 }
        set { mutateLayout { $0.priority = newValue } }
    }
    public var pressColor: ColorRef? {
        get { rare?.v.interact?.v.pressColor ?? nil }
        set { mutateInteract { $0.pressColor = newValue } }
    }
    public var tapOnPress: Bool {
        get { rare?.v.interact?.v.tapOnPress ?? false }
        set { mutateInteract { $0.tapOnPress = newValue } }
    }
    public var moveDisabled: Bool {
        get { rare?.v.interact?.v.moveDisabled ?? false }
        set { mutateInteract { $0.moveDisabled = newValue } }
    }
    public var pressScale: CGFloat {
        get { rare?.v.interact?.v.pressScale ?? 1 }
        set { mutateInteract { $0.pressScale = newValue } }
    }
    public var hoverColor: ColorRef? {
        get { rare?.v.interact?.v.hoverColor ?? nil }
        set { mutateInteract { $0.hoverColor = newValue } }
    }
    public var ripple: ColorRef? {
        get { rare?.v.interact?.v.ripple ?? nil }
        set { mutateInteract { $0.ripple = newValue } }
    }
    public var pressOpacity: CGFloat {
        get { rare?.v.interact?.v.pressOpacity ?? 0.6 }
        set { mutateInteract { $0.pressOpacity = newValue } }
    }
    public var onLongPress: Int32? {
        get { rare?.v.interact?.v.onLongPress ?? nil }
        set { mutateInteract { $0.onLongPress = newValue } }
    }
    public var onSwipe: Int32? {
        get { rare?.v.interact?.v.onSwipe ?? nil }
        set { mutateInteract { $0.onSwipe = newValue } }
    }
    public var onHover: Int32? {
        get { rare?.v.interact?.v.onHover ?? nil }
        set { mutateInteract { $0.onHover = newValue } }
    }
    public var onRemove: Int32? {
        get { rare?.v.interact?.v.onRemove ?? nil }
        set { mutateInteract { $0.onRemove = newValue } }
    }
    public var onScrub: Int32? {
        get { rare?.v.interact?.v.onScrub ?? nil }
        set { mutateInteract { $0.onScrub = newValue } }
    }
    public var onPage: Int32? {
        get { rare?.v.interact?.v.onPage ?? nil }
        set { mutateInteract { $0.onPage = newValue } }
    }
    public var hoverImage: String {
        get { rare?.v.interact?.v.hoverImage ?? "" }
        set { if newValue.isEmpty && rare?.v.interact == nil { return }; mutateInteract { $0.hoverImage = newValue } }
    }
    public var pressImage: String {
        get { rare?.v.interact?.v.pressImage ?? "" }
        set { if newValue.isEmpty && rare?.v.interact == nil { return }; mutateInteract { $0.pressImage = newValue } }
    }
    public var hoverTint: ColorRef? {
        get { rare?.v.interact?.v.hoverTint }
        set { if newValue == nil && rare?.v.interact == nil { return }; mutateInteract { $0.hoverTint = newValue } }
    }
    public var pressTint: ColorRef? {
        get { rare?.v.interact?.v.pressTint }
        set { if newValue == nil && rare?.v.interact == nil { return }; mutateInteract { $0.pressTint = newValue } }
    }
    public var cursor: String {
        get { rare?.v.interact?.v.cursor ?? "" }
        set { if newValue.isEmpty && rare?.v.interact == nil { return }; mutateInteract { $0.cursor = newValue } }
    }
    public var tooltip: String {
        get { rare?.v.interact?.v.tooltip ?? "" }
        set { if newValue.isEmpty && rare?.v.interact == nil { return }; mutateInteract { $0.tooltip = newValue } }
    }
    public var hasStateContent: Bool {
        guard let i = rare?.v.interact else { return false }
        return !i.v.hoverImage.isEmpty || !i.v.pressImage.isEmpty || i.v.hoverTint != nil || i.v.pressTint != nil
    }
    public var onDrop: Int32? {
        get { rare?.v.interact?.v.onDrop ?? nil }
        set { mutateInteract { $0.onDrop = newValue } }
    }
    public var onDropHover: Int32? {
        get { rare?.v.interact?.v.onDropHover ?? nil }
        set { mutateInteract { $0.onDropHover = newValue } }
    }
    public var onDoubleTap: Int32? {
        get { rare?.v.interact?.v.onDoubleTap ?? nil }
        set { mutateInteract { $0.onDoubleTap = newValue } }
    }
    public var onTextAction: Int32? {
        get { rare?.v.interact?.v.onTextAction ?? nil }
        set { mutateInteract { $0.onTextAction = newValue } }
    }
    public var onMagnify: Int32? {
        get { rare?.v.interact?.v.onMagnify ?? nil }
        set { mutateInteract { $0.onMagnify = newValue } }
    }
    public var onRotate: Int32? {
        get { rare?.v.interact?.v.onRotate ?? nil }
        set { mutateInteract { $0.onRotate = newValue } }
    }
    public var onPress: Int32? {
        get { rare?.v.interact?.v.onPress ?? nil }
        set { mutateInteract { $0.onPress = newValue } }
    }
    public var onScroll: Int32? {
        get { rare?.v.interact?.v.onScroll ?? nil }
        set { mutateInteract { $0.onScroll = newValue } }
    }
    public var onLook: Int32? {
        get { rare?.v.interact?.v.onLook ?? nil }
        set { mutateInteract { $0.onLook = newValue } }
    }
    public var onFocus: Int32? {
        get { rare?.v.interact?.v.onFocus ?? nil }
        set { mutateInteract { $0.onFocus = newValue } }
    }
    public var dropKinds: UInt8 {
        get { rare?.v.interact?.v.dropKinds ?? RareInteract.defaults.dropKinds }
        set { mutateInteract { $0.dropKinds = newValue } }
    }
    public var justify: String {
        get { rare?.v.text?.v.justify ?? "" }
        set { mutateText { $0.justify = newValue } }
    }
    public var minWidth: CGFloat? {
        get { rare?.v.layout?.v.minWidth ?? nil }
        set { mutateLayout { $0.minWidth = newValue } }
    }
    public var minHeight: CGFloat? {
        get { rare?.v.layout?.v.minHeight ?? nil }
        set { mutateLayout { $0.minHeight = newValue } }
    }
    public var steps: Value {
        get { rare?.v.control?.v.steps ?? .null }
        set { mutateControl { $0.steps = newValue } }
    }
    public var markers: Value {
        get { rare?.v.control?.v.markers ?? .null }
        set { mutateControl { $0.markers = newValue } }
    }
    public var gradient: Value {
        get { rare?.v.fx?.v.gradient ?? .null }
        set { mutateFx { $0.gradient = newValue } }
    }
    public var shadowStyle: Value {
        get { rare?.v.fx?.v.shadowStyle ?? .null }
        set { mutateFx { $0.shadowStyle = newValue } }
    }
    public var blur: CGFloat {
        get { rare?.v.fx?.v.blur ?? 0 }
        set { mutateFx { $0.blur = newValue } }
    }
    public var rotation3D: Value {
        get { rare?.v.fx?.v.rotation3D ?? .null }
        set { mutateFx { $0.rotation3D = newValue } }
    }
    public var pointerTransform: Value {
        get { rare?.v.fx?.v.pointerTransform ?? .null }
        set { mutateFx { $0.pointerTransform = newValue } }
    }
    public var alphaMorphology: Value {
        get { rare?.v.fx?.v.alphaMorphology ?? .null }
        set { mutateFx { $0.alphaMorphology = newValue } }
    }
    public var mask: Value {
        get { rare?.v.fx?.v.mask ?? .null }
        set { mutateFx { $0.mask = newValue } }
    }
    public var pathData: String {
        get { rare?.v.fx?.v.pathData ?? "" }
        set { mutateFx { $0.pathData = newValue } }
    }
    public var shader: Value {
        get { rare?.v.fx?.v.shader ?? .null }
        set { mutateFx { $0.shader = newValue } }
    }
    public var physics: Value {
        get { rare?.v.fx?.v.physics ?? .null }
        set { mutateFx { $0.physics = newValue } }
    }
    public var body: Value {
        get { rare?.v.fx?.v.body ?? .null }
        set { mutateFx { $0.body = newValue } }
    }
    public var joint: Value {
        get { rare?.v.fx?.v.joint ?? .null }
        set { mutateFx { $0.joint = newValue } }
    }
    public var scene3d: Value {
        get { rare?.v.fx?.v.scene3d ?? .null }
        set { mutateFx { $0.scene3d = newValue } }
    }
    public var node3d: Value {
        get { rare?.v.fx?.v.node3d ?? .null }
        set { mutateFx { $0.node3d = newValue } }
    }
    public var panel3d: Value {
        get { rare?.v.fx?.v.panel3d ?? .null }
        set { mutateFx { $0.panel3d = newValue } }
    }
    public var game: Value {
        get { rare?.v.fx?.v.game ?? .null }
        set { mutateFx { $0.game = newValue } }
    }
    public var sound: Value {
        get { rare?.v.fx?.v.sound ?? .null }
        set { mutateFx { $0.sound = newValue } }
    }
    public var audio: Value {
        get { rare?.v.fx?.v.audio ?? .null }
        set { mutateFx { $0.audio = newValue } }
    }
    public var snapshotSource: Value {
        get { rare?.v.fx?.v.snapshotSource ?? .null }
        set { mutateFx { $0.snapshotSource = newValue } }
    }
    public var particles: Value {
        get { rare?.v.fx?.v.particles ?? .null }
        set { mutateFx { $0.particles = newValue } }
    }
    public var replicate: Value {
        get { rare?.v.fx?.v.replicate ?? .null }
        set { mutateFx { $0.replicate = newValue } }
    }
    public var transform: Value {
        get { rare?.v.fx?.v.transform ?? .null }
        set { mutateFx { $0.transform = newValue } }
    }
    public var anchor: Value {
        get { rare?.v.fx?.v.anchor ?? .null }
        set { mutateFx { $0.anchor = newValue } }
    }
    public var blend: String {
        get { rare?.v.fx?.v.blend ?? "" }
        set { mutateFx { $0.blend = newValue } }
    }
    public var sampling: String {
        get { rare?.v.fx?.v.sampling ?? "" }
        set { mutateFx { $0.sampling = newValue } }
    }
    public var backdrop: Value {
        get { rare?.v.fx?.v.backdrop ?? .null }
        set { mutateFx { $0.backdrop = newValue } }
    }
    public var stroke: Value {
        get { rare?.v.fx?.v.stroke ?? .null }
        set { mutateFx { $0.stroke = newValue } }
    }
    public var dash: Value {
        get { rare?.v.fx?.v.dash ?? .null }
        set { mutateFx { $0.dash = newValue } }
    }
    public var lineCap: String {
        get { rare?.v.fx?.v.lineCap ?? "" }
        set { mutateFx { $0.lineCap = newValue } }
    }
    public var lineJoin: String {
        get { rare?.v.fx?.v.lineJoin ?? "" }
        set { mutateFx { $0.lineJoin = newValue } }
    }
    public var fillRule: String {
        get { rare?.v.fx?.v.fillRule ?? "" }
        set { mutateFx { $0.fillRule = newValue } }
    }
    public var speed: CGFloat {
        get { rare?.v.fx?.v.speed ?? 1 }
        set { mutateFx { $0.speed = newValue } }
    }
    public var timeOffset: CGFloat {
        get { rare?.v.fx?.v.timeOffset ?? 0 }
        set { mutateFx { $0.timeOffset = newValue } }
    }
    public var beginTime: CGFloat {
        get { rare?.v.fx?.v.beginTime ?? 0 }
        set { mutateFx { $0.beginTime = newValue } }
    }
    public var scrub: CGFloat? {
        get { rare?.v.fx?.v.scrub }
        set { mutateFx { $0.scrub = newValue } }
    }
    public var vector: LoomVector? {
        get { rare?.v.fx?.v.vector }
        set { mutateFx { $0.vector = newValue } }
    }
    public var rasterize: Value {
        get { rare?.v.fx?.v.rasterize ?? .null }
        set { mutateFx { $0.rasterize = newValue } }
    }
    public var pixelCenter: Bool {
        get { rare?.v.pixelCenter ?? false }
        set { mutateRare { $0.pixelCenter = newValue } }
    }
    public var fractionalFrame: Bool {
        get { rare?.v.fractionalFrame ?? false }
        set { mutateRare { $0.fractionalFrame = newValue } }
    }
    public var layoutDirection: UInt8 {
        get { rare?.v.layoutDirection ?? 0 }
        set { mutateRare { $0.layoutDirection = newValue } }
    }
    public var flipsForRightToLeft: Bool {
        get { rare?.v.flipsForRightToLeft ?? false }
        set { mutateRare { $0.flipsForRightToLeft = newValue } }
    }
    public static let inheritedDirection: UInt8 = 0
    public static let leftToRightDirection: UInt8 = 1
    public static let rightToLeftDirection: UInt8 = 2
    static func direction(_ v: Value) -> UInt8 {
        switch v.text {
        case "leftToRight", "ltr": return leftToRightDirection
        case "rightToLeft", "rtl": return rightToLeftDirection
        default: return inheritedDirection
        }
    }
    public var roundCenter: Bool {
        get { rare?.v.roundCenter ?? false }
        set { mutateRare { $0.roundCenter = newValue } }
    }

    var roundCenterX: Bool {
        get { rare?.v.roundCenterX ?? false }
        set { mutateRare { $0.roundCenterX = newValue } }
    }
    var pixelShares: Bool {
        get { rare?.v.pixelShares ?? false }
        set { mutateRare { $0.pixelShares = newValue } }
    }
    public var ceilShares: Bool {
        get { rare?.v.ceilShares ?? false }
        set { mutateRare { $0.ceilShares = newValue } }
    }
    public var aboveNatives: Bool {
        get { rare?.v.aboveNatives ?? false }
        set { mutateRare { $0.aboveNatives = newValue } }
    }
    public var aboveNativesInScroll: Bool {
        get { rare?.v.aboveNativesInScroll ?? false }
        set { mutateRare { $0.aboveNativesInScroll = newValue } }
    }

    public var belowNatives: Bool {
        get { rare?.v.belowNatives ?? false }
        set { mutateRare { $0.belowNatives = newValue } }
    }

    public var scrollIndicators: Bool {
        get { rare?.v.scrollIndicators ?? true }
        set { mutateRare { $0.scrollIndicators = newValue } }
    }

    public var bendsBottom: Bool {
        get { rare?.v.bendsBottom ?? false }
        set { mutateRare { $0.bendsBottom = newValue } }
    }

    public var yieldsToControls: Bool {
        get { rare?.v.yieldsToControls ?? false }
        set { mutateRare { $0.yieldsToControls = newValue } }
    }

    public var declinesFocus: Bool {
        get { rare?.v.declinesFocus ?? false }
        set { mutateRare { $0.declinesFocus = newValue } }
    }
    public var dragThreshold: CGFloat? {
        get { rare?.v.dragThreshold }
        set { mutateRare { $0.dragThreshold = newValue } }
    }
    public var longPressDelay: Double? {
        get { rare?.v.longPressDelay }
        set { mutateRare { $0.longPressDelay = newValue } }
    }
    public var onAppear: Int32? {
        get { rare?.v.onAppear }
        set { mutateRare { $0.onAppear = newValue } }
    }
    public var onDisappear: Int32? {
        get { rare?.v.onDisappear }
        set { mutateRare { $0.onDisappear = newValue } }
    }
    public var flightSource: String {
        get { rare?.v.flightSource ?? "" }
        set { mutateRare { $0.flightSource = newValue } }
    }
    public var flightTarget: Value {
        get { rare?.v.flightTarget ?? .null }
        set { mutateRare { $0.flightTarget = newValue } }
    }

    public var rowPin: Value {
        get { rare?.v.rowPin ?? .null }
        set { mutateRare { $0.rowPin = newValue } }
    }

    public var scrollPath: Value {
        get { rare?.v.scrollPath ?? .null }
        set { mutateRare { $0.scrollPath = newValue } }
    }
    public var onFlight: Int32? {
        get { rare?.v.onFlight }
        set { mutateRare { $0.onFlight = newValue } }
    }
    public var embedState: Value {
        get { rare?.v.embedState ?? .null }
        set { mutateRare { $0.embedState = newValue } }
    }
    public var symbol: Value {
        get { rare?.v.symbol ?? .null }
        set { mutateRare { $0.symbol = newValue } }
    }
    public var skipsTab: Bool {
        get { rare?.v.skipsTab ?? false }
        set { mutateRare { $0.skipsTab = newValue } }
    }
    public var busy: Bool {
        get { rare?.v.busy ?? false }
        set { mutateRare { $0.busy = newValue } }
    }

    public var hitThrough: Bool {
        get { rare?.v.hitThrough ?? false }
        set { mutateRare { $0.hitThrough = newValue } }
    }
    public var roundHit: Bool {
        get { rare?.v.roundHit ?? false }
        set { mutateRare { $0.roundHit = newValue } }
    }

    public var holdsFirst: Bool {
        get { rare?.v.holdsFirst ?? false }
        set { mutateRare { $0.holdsFirst = newValue } }
    }

    public var linearGray: Bool {
        get { rare?.v.linearGray ?? false }
        set { mutateRare { $0.linearGray = newValue } }
    }

    public var originalColors: Bool {
        get { rare?.v.originalColors ?? false }
        set { mutateRare { $0.originalColors = newValue } }
    }

    public var greyTint: Bool {
        get { rare?.v.greyTint ?? false }
        set { mutateRare { $0.greyTint = newValue } }
    }

    public var windowPointerPress: Bool {
        get { rare?.v.windowPointerPress ?? false }
        set { mutateRare { $0.windowPointerPress = newValue } }
    }

    public var caretColor: ColorRef? {
        get { rare?.v.caretColor ?? nil }
        set { mutateRare { $0.caretColor = newValue } }
    }

    public var morphRadius: Value {
        get { rare?.v.morphRadius ?? .null }
        set { mutateRare { $0.morphRadius = newValue } }
    }

    public var alignsOverflow: Bool {
        get { rare?.v.alignsOverflow ?? false }
        set { mutateRare { $0.alignsOverflow = newValue } }
    }
    public var stripWheel: Bool {
        get { rare?.v.stripWheel ?? false }
        set { mutateRare { $0.stripWheel = newValue } }
    }
    public var stripPassesWheel: Bool {
        get { rare?.v.stripPassesWheel ?? false }
        set { if !newValue && rare == nil { return }; mutateRare { $0.stripPassesWheel = newValue } }
    }
    public var blocksPaging: Bool {
        get { rare?.v.blocksPaging ?? false }
        set { if !newValue && rare == nil { return }; mutateRare { $0.blocksPaging = newValue } }
    }
    public var swallowsScroll: Bool {
        get { rare?.v.swallowsScroll ?? false }
        set { if !newValue && rare == nil { return }; mutateRare { $0.swallowsScroll = newValue } }
    }
    public var controlled: Bool {
        get { rare?.v.controlled ?? false }
        set { if !newValue && rare == nil { return }; mutateRare { $0.controlled = newValue } }
    }
    public var overlapping: Bool {
        get { rare?.v.text?.v.overlapping ?? false }
        set { mutateText { $0.overlapping = newValue } }
    }
    public var fit: Bool {
        get { rare?.v.text?.v.fit ?? false }
        set { mutateText { $0.fit = newValue } }
    }
    public var glassSize: String {
        get { rare?.v.text?.v.glassSize ?? "" }
        set { mutateText { $0.glassSize = newValue } }
    }
    public var compact: Bool {
        get { rare?.v.text?.v.compact ?? false }
        set { mutateText { $0.compact = newValue } }
    }
    public var margin: Insets? {
        get { rare?.v.layout?.v.margin }
        set { mutateLayout { $0.margin = newValue } }
    }
    public var widthPercent: CGFloat? {
        get { rare?.v.layout?.v.widthPercent }
        set { mutateLayout { $0.widthPercent = newValue } }
    }
    public var heightPercent: CGFloat? {
        get { rare?.v.layout?.v.heightPercent }
        set { mutateLayout { $0.heightPercent = newValue } }
    }
    public var corners: Value {
        get { rare?.v.layout?.v.corners ?? .null }
        set { mutateLayout { $0.corners = newValue } }
    }
    public var borderSides: Value {
        get { rare?.v.layout?.v.borderSides ?? .null }
        set { mutateLayout { $0.borderSides = newValue } }
    }
    public var contentInsets: Value {
        get { rare?.v.layout?.v.contentInsets ?? .null }
        set { mutateLayout { $0.contentInsets = newValue } }
    }
    public var scrollerInsets: Value {
        get { rare?.v.layout?.v.scrollerInsets ?? .null }
        set { mutateLayout { $0.scrollerInsets = newValue } }
    }
    public var alignSelf: Value {
        get { rare?.v.layout?.v.alignSelf ?? .null }
        set { mutateLayout { $0.alignSelf = newValue } }
    }
    public var layoutBox: (margin: Insets?, width: CGFloat?, height: CGFloat?)? {
        guard let l = rare?.v.layout else { return nil }
        let m = l.v.margin, w = l.v.widthPercent, h = l.v.heightPercent
        if m == nil && w == nil && h == nil { return nil }
        return (m, w, h)
    }
    public var alignSelfValue: Value? {
        guard let l = rare?.v.layout, case .string = l.v.alignSelf else { return nil }
        return l.v.alignSelf
    }
    public var hasBoxShape: Bool {
        guard let b = rare else { return false }
        if let l = b.v.layout, l.v.corners != .null || l.v.borderSides != .null { return true }
        guard b.v.borderWidth > 0, let f = b.v.fx else { return false }
        return f.v.dash != .null && f.v.pathData.isEmpty

    }
    public var progress: Double? {
        get { rare?.v.control?.v.progress }
        set { mutateControl { $0.progress = newValue } }
    }
    public var progressUpdateID: Int? {
        get { rare?.v.control?.v.progressUpdateID }
        set { mutateControl { $0.progressUpdateID = newValue } }
    }
    public var finishRingFadeOnUpdate: Bool {
        get { rare?.v.control?.v.finishRingFadeOnUpdate ?? false }
        set { mutateControl { $0.finishRingFadeOnUpdate = newValue } }
    }
    public var pager: Bool {
        get { rare?.v.control?.v.pager ?? false }
        set { mutateControl { $0.pager = newValue } }
    }
    public var elastic: LoomElastic {
        get { rare?.v.control?.v.elastic ?? .both }
        set { mutateControl { $0.elastic = newValue } }
    }
    public var stripElastic: LoomElastic { rare?.v.control?.v.elastic ?? .none }
    public var position: Double? {
        get { rare?.v.control?.v.position }
        set { mutateControl { $0.position = newValue } }
    }
    public var lineWidth: CGFloat? {
        get { rare?.v.control?.v.lineWidth }
        set { mutateControl { $0.lineWidth = newValue } }
    }
    public var knob: CGFloat? {
        get { rare?.v.control?.v.knob }
        set { if newValue == nil && rare?.v.control == nil { return }; mutateControl { $0.knob = newValue } }
    }
    public var origin: Double? {
        get { rare?.v.control?.v.origin }
        set { if newValue == nil && rare?.v.control == nil { return }; mutateControl { $0.origin = newValue } }
    }
    public var step: Double? {
        get { rare?.v.control?.v.step }
        set { mutateControl { $0.step = newValue } }
    }
    public var accessibilityAction: String {
        get { rare?.v.access?.v.accessibilityAction ?? "" }
        set { mutateAccess { $0.accessibilityAction = newValue } }
    }
    public var accessibilityActions: [String] {
        get { rare?.v.access?.v.accessibilityActions ?? [] }
        set { mutateAccess { $0.accessibilityActions = newValue } }
    }
    public var onAccessibilityAction: Int32? {
        get { rare?.v.access?.v.onAccessibilityAction }
        set { mutateAccess { $0.onAccessibilityAction = newValue } }
    }

    public var onAccessibilityPress: Int32? {
        get { rare?.v.access?.v.onAccessibilityPress }
        set { mutateAccess { $0.onAccessibilityPress = newValue } }
    }

    public var onAccessibilityAdjust: Int32? {
        get { rare?.v.access?.v.onAccessibilityAdjust }
        set { mutateAccess { $0.onAccessibilityAdjust = newValue } }
    }
    public var twist: Bool {
        get { rare?.v.control?.v.twist ?? true }
        set { mutateControl { $0.twist = newValue } }
    }
    public var clockwise: Bool {
        get { rare?.v.control?.v.clockwise ?? true }
        set { mutateControl { $0.clockwise = newValue } }
    }
    public var vertical: Bool {
        get { rare?.v.control?.v.vertical ?? false }
        set { mutateControl { $0.vertical = newValue } }
    }
    public var cancelIcon: String {
        get { rare?.v.control?.v.cancelIcon ?? "" }
        set { mutateControl { $0.cancelIcon = newValue } }
    }
    public var iconOffset: CGPoint {
        get { rare?.v.control?.v.iconOffset ?? .zero }
        set { mutateControl { $0.iconOffset = newValue } }
    }
    public var inset: CGFloat {
        get { rare?.v.control?.v.inset ?? 0 }
        set { mutateControl { $0.inset = newValue } }
    }
    public var cutout: Bool {
        get { rare?.v.control?.v.cutout ?? false }
        set { mutateControl { $0.cutout = newValue } }
    }
    public var badge: CGRect? {
        get { rare?.v.control?.v.badge }
        set { mutateControl { $0.badge = newValue } }
    }
    public var animated: Bool {
        get { rare?.v.control?.v.animated ?? true }
        set { mutateControl { $0.animated = newValue } }
    }
    public var force: Bool {
        get { rare?.v.control?.v.force ?? false }
        set { mutateControl { $0.force = newValue } }
    }
    public var loading: Bool {
        get { rare?.v.control?.v.loading ?? false }
        set { mutateControl { $0.loading = newValue } }
    }
    public var chartType: String {
        get { rare?.v.control?.v.chart?.v.chartType ?? "line" }
        set { mutateChart { $0.chartType = newValue } }
    }
    public var series: Value {
        get { rare?.v.control?.v.chart?.v.series ?? .null }
        set { mutateChart { $0.series = newValue } }
    }
    public var axisX: Value {
        get { rare?.v.control?.v.chart?.v.axisX ?? .null }
        set { mutateChart { $0.axisX = newValue } }
    }
    public var chartRange: Value {
        get { rare?.v.control?.v.chart?.v.chartRange ?? .null }
        set { mutateChart { $0.chartRange = newValue } }
    }
    public var chartVisible: Value {
        get { rare?.v.control?.v.chart?.v.chartVisible ?? .null }
        set { mutateChart { $0.chartVisible = newValue } }
    }
    public var chartOptions: Value {
        get { rare?.v.control?.v.chart?.v.chartOptions ?? .null }
        set { mutateChart { $0.chartOptions = newValue } }
    }
    public var chartRangeBinding: Int32? {
        get { rare?.v.control?.v.chart?.v.chartRangeBinding }
        set { mutateChart { $0.chartRangeBinding = newValue } }
    }
    public var chartVisibleBinding: Int32? {
        get { rare?.v.control?.v.chart?.v.chartVisibleBinding }
        set { mutateChart { $0.chartVisibleBinding = newValue } }
    }
    public var onZoom: Int32? {
        get { rare?.v.control?.v.chart?.v.onZoom }
        set { mutateChart { $0.onZoom = newValue } }
    }
    public var onZoomOut: Int32? {
        get { rare?.v.control?.v.chart?.v.onZoomOut }
        set { mutateChart { $0.onZoomOut = newValue } }
    }
    public var maskContent: Bool {
        get { rare?.v.fx?.v.maskContent ?? false }
        set { mutateFx { $0.maskContent = newValue } }
    }
    public var preventsCapture: Bool {
        get { rare?.v.fx?.v.preventsCapture ?? false }
        set { mutateFx { $0.preventsCapture = newValue } }
    }
    public var hidesBackface: Bool {
        get { rare?.v.fx?.v.hidesBackface ?? false }
        set { mutateFx { $0.hidesBackface = newValue } }
    }
    public var cube: Value {
        get { rare?.v.fx?.v.cube ?? .null }
        set { mutateFx { $0.cube = newValue } }
    }
    public var hasEffects: Bool {
        guard rare != nil else { return false }
        return hasNonShapeEffects || hasBoxShape
    }

    public var hasNonShapeEffects: Bool {
        guard let f = rare?.v.fx else { return false }
        return f.v.shader != .null || f.v.gradient != .null || f.v.shadowStyle != .null || f.v.blur > 0 || f.v.rotation3D != .null || (f.v.mask != .null && f.v.mask != .string("row") && f.v.mask != .string("thumb")) || f.v.preventsCapture || f.v.hidesBackface || f.v.cube != .null || !f.v.pathData.isEmpty || Style.surface(f)
    }
    public var hasSurface: Bool {
        get {
            guard let f = rare?.v.fx else { return false }
            return Style.surface(f)
        }
    }
    static func surface(_ f: RareFxBox) -> Bool {
        f.v.alphaMorphology != .null || f.v.pointerTransform != .null || f.v.particles != .null || f.v.replicate != .null || f.v.transform != .null || f.v.anchor != .null || !f.v.blend.isEmpty || !f.v.sampling.isEmpty || f.v.backdrop != .null
            || f.v.stroke != .null || f.v.dash != .null || !f.v.lineCap.isEmpty || !f.v.lineJoin.isEmpty || !f.v.fillRule.isEmpty
            || f.v.speed != 1 || f.v.timeOffset != 0 || f.v.beginTime != 0 || f.v.scrub != nil || f.v.maskContent
    }
    public var flightTargetId: String? {
        let id: String?
        switch flightTarget {
        case let .string(name): id = name
        case let .record(fields): id = fields["id"]?.asString
        default: id = nil
        }
        return id?.isEmpty == false ? id : nil
    }
    public var needsLayer: Bool {
        if background != nil || opacity < 1 || clip { return true }
        guard let b = rare else { return false }
        if flightTargetId != nil || b.v.rowPin != .null || b.v.scrollPath != .null { return true }
        if b.v.borderWidth > 0 || b.v.shadow > 0 || b.v.scale != 1 || b.v.scaleX != 1 || b.v.scaleY != 1 || b.v.rotation != 0 || b.v.offsetX != 0 || b.v.offsetY != 0 || b.v.animation > 0 { return true }
        if let i = b.v.interact, i.v.pressColor != nil || i.v.hoverColor != nil || i.v.ripple != nil || i.v.pressScale != 1 { return true }
        if let m = b.v.motion, m.v.colorCurve != nil || (!m.v.transition.isEmpty && m.v.transition != "none") || m.v.keyframes != nil || !m.v.matchedGeometry.isEmpty || m.v.zIndex != 0 { return true }
        if let f = b.v.fx, !f.v.contentTransition.isEmpty || b.v.hasPhysics { return true }
        if let c = b.v.control, c.v.glassGroup >= 0 || c.v.onReveal != nil && c.v.reveal != .null { return true }
        return hasEffects
    }
    public var stepCount: Int { steps.asList?.count ?? 0 }
    public var stepsTitled: Bool {
        guard let list = steps.asList else { return false }
        return list.contains {
            if case let .record(r) = $0 { return r["title"] != nil }
            return true
        }
    }

    public var secure: Bool {
        get { rare?.v.text?.v.secure ?? false }
        set { mutateText { $0.secure = newValue } }
    }
    public var limit: Int {
        get { rare?.v.text?.v.limit ?? 0 }
        set { mutateText { $0.limit = newValue } }
    }
    public var secretField: String {
        get { rare?.v.text?.v.secretField ?? "" }
        set { mutateText { $0.secretField = newValue } }
    }
    public var secretText: String {
        get { rare?.v.text?.v.secretText ?? "" }
        set { mutateText { $0.secretText = newValue } }
    }
    public var secretFormat: String {
        get { rare?.v.text?.v.secretFormat ?? "" }
        set { mutateText { $0.secretFormat = newValue } }
    }
    public var allow: String {
        get { rare?.v.text?.v.allow ?? "" }
        set { mutateText { $0.allow = newValue } }
    }
    public var prefix: String {
        get { rare?.v.text?.v.prefix ?? "" }
        set { mutateText { $0.prefix = newValue } }
    }
    public var suffix: String {
        get { rare?.v.text?.v.suffix ?? "" }
        set { mutateText { $0.suffix = newValue } }
    }
    public var contentType: String {
        get { rare?.v.text?.v.contentType ?? "" }
        set { mutateText { $0.contentType = newValue } }
    }

    public var rawText = ""
    @inlinable
    public var text: String {
        get {
            if !rawText.isEmpty { return rawText }
            let s = spans
            return s.isNull ? "" : LoomSpans.plainText(s)
        }
        set { rawText = newValue }
    }
    public var spacing: CGFloat? = nil
    private(set) var alignCode: UInt8 = 0
    public var align: Value = .null {
        didSet {
            if case .null = align { alignCode = 0 } else { alignCode = Style.alignUnparsed }
        }
    }
    public var padding = Insets()
    public var width: CGFloat? = nil
    public var height: CGFloat? = nil
    public var maxWidth: CGFloat? = nil
    public var maxHeight: CGFloat? = nil
    public var grow: CGFloat = 0
    public var background: ColorRef? = nil
    public var foreground: ColorRef? = nil
    public var cornerRadius: CGFloat = 0
    public var opacity: CGFloat = 1
    public var font = FontSpec()
    public var fontSet = false
    public var lineLimit = 0
    public var textAlign: Align = .start
    public var naturalTextAlignment = false
    public var image = ""
    public var value: Double = 0
    public var onTap: Int32? = nil
    public var binding: Int32? = nil
    public var hidden = false
    public var clip = false
    public var disabled = false

    static let alignUnparsed: UInt8 = 0x40

    static func alignCode(_ v: Value) -> UInt8 {
        if case .null = v { return 0 }
        return 0x80 | Align(v, axis: 0).rawValue | Align(v, axis: 1).rawValue << 2 | (LayoutEngine.isBaseline(v) ? 0x10 : 0)
    }

    mutating func cacheAlignCode(_ code: UInt8) {
        alignCode = code
    }

    public init() {}

    mutating func applyFont(_ key: PropKey, _ v: Value) {
        switch key {
        case .font:
            if let size = v.asDouble, v.asString == nil { font.size = Style.fontSize(size) } else { font.style = v == .null ? nil : v.text }
        case .fontSize: font.size = v.asDouble.flatMap { Style.fontSize($0) }
        case .fontWeight: font.weight = v == .null ? nil : v.text
        case .fontDesign: font.design = FontSpec.designCode(v)
        case .fontFeatures: font.featureSet = LoomFontFeatures.set(of: v)
        default:
            if v.asString == "digits" {
                font.monospaced = false
                font.digits = true
            } else {
                font.monospaced = v == .null ? nil : v.isTruthy
                font.digits = nil
            }
        }
    }

    private mutating func editMargin(_ f: (inout Insets) -> Void) {
        var m = margin ?? Insets()
        f(&m)
        margin = m == Insets() ? nil : m
    }

    static func percent(_ v: Value) -> CGFloat? {
        guard case let .string(s) = v, s.hasSuffix("%"), let n = Double(String(s.dropLast())), n.isFinite, n >= 0 else { return nil }
        return CGFloat(min(n, 1000)) / 100
    }

    static func length(_ v: Value) -> CGFloat? {
        if case let .string(s) = v, s == "infinity" || s == "fill" || s == "inf" { return .infinity }
        guard let d = v.asDouble, !d.isNaN else { return nil }
        return d == .infinity ? .infinity : CGFloat(max(-LoomRuntimeLimits.coordinate, min(LoomRuntimeLimits.coordinate, d)))
    }

    static func number(_ v: Value) -> Double? {
        guard let d = v.asDouble, !d.isNaN else { return nil }
        return d
    }

    static func finite(_ v: Value) -> CGFloat? {
        guard let d = v.asDouble, d.isFinite else { return nil }
        return CGFloat(max(-LoomRuntimeLimits.coordinate, min(LoomRuntimeLimits.coordinate, d)))
    }

    static func fontSize(_ d: Double) -> CGFloat? {
        d.isFinite ? CGFloat(max(0, min(LoomRuntimeLimits.fontSize, d))) : nil
    }

    static func opacity(_ v: Value) -> CGFloat { finite(v) ?? 1 }

    static func applyPose(_ key: PropKey, _ v: Value, to rare: inout RareBox?) {
        let number = finite(v)
        mutateStyleBox(&rare) {
            switch key {
            case .offsetX: $0.offsetX = number ?? 0
            case .offsetY: $0.offsetY = number ?? 0
            case .scale: $0.scale = number ?? 1
            case .scaleX: $0.scaleX = number ?? 1
            case .scaleY: $0.scaleY = number ?? 1
            case .rotation: $0.rotation = number ?? 0
            default: break
            }
        }
    }

    mutating func apply(_ key: PropKey, _ v: Value) {
        switch key {
        case .text: text = v.text
        case .spacing: spacing = Style.finite(v)
        case .align: align = v
        case .padding:
            let p = Style.finite(v) ?? 0
            padding = Insets(top: p, leading: p, bottom: p, trailing: p)
        case .paddingH: let p = Style.finite(v) ?? 0; padding.leading = p; padding.trailing = p
        case .paddingV: let p = Style.finite(v) ?? 0; padding.top = p; padding.bottom = p
        case .paddingTop: padding.top = Style.finite(v) ?? 0
        case .paddingBottom: padding.bottom = Style.finite(v) ?? 0
        case .paddingLeading: padding.leading = Style.finite(v) ?? 0
        case .paddingTrailing: padding.trailing = Style.finite(v) ?? 0
        case .width:
            if let pct = Style.percent(v) { width = nil; widthPercent = pct } else { width = Style.length(v); if widthPercent != nil { widthPercent = nil } }
        case .height:
            if let pct = Style.percent(v) { height = nil; heightPercent = pct } else { height = Style.length(v); if heightPercent != nil { heightPercent = nil } }
        case .minWidth: minWidth = Style.length(v)
        case .maxWidth: maxWidth = Style.length(v)
        case .minHeight: minHeight = Style.length(v)
        case .maxHeight: maxHeight = Style.length(v)
        case .grow: grow = Style.finite(v) ?? (v.isTruthy ? 1 : 0)
        case .background: background = ColorRef(v)
        case .foreground: foreground = ColorRef.operand(v)
        case .tint: tint = ColorRef(v)
        case .cornerRadius: cornerRadius = Style.finite(v) ?? 0
        case .borderColor: borderColor = ColorRef.operand(v)
        case .borderWidth: borderWidth = Style.finite(v) ?? 0
        case .opacity: opacity = Style.opacity(v)
        case .shadow: shadow = Style.finite(v) ?? 0
        case .font, .fontSize, .fontWeight, .monospaced, .fontDesign, .fontFeatures:
            fontSet = true
            applyFont(key, v)
        case .lineLimit: lineLimit = max(0, v.asInt ?? 0)
        case .textAlign:
            textAlign = Align(v, default: .start)
            naturalTextAlignment = v.text == "natural"
        case .image: image = v.text
        case .value: value = Style.number(v) ?? 0
        case .minValue: minValue = Style.number(v) ?? 0
        case .maxValue: maxValue = Style.number(v) ?? 1
        case .placeholder: placeholder = v.text
        case .columns:
            columns = max(1, min(64, v.asInt ?? 2))
            gridMode = true
        case .rowSpacing: rowSpacing = Style.finite(v)
        case .minCellWidth:
            minCellWidth = max(0, Style.finite(v) ?? 0)
            gridMode = true
        case .cellHeight: cellHeight = max(0, Style.finite(v) ?? 0)
        case .hidden: hidden = v.isTruthy
        case .clip: clip = v.isTruthy
        case .animation:
            let (duration, curve) = LoomCurve.parse(v)
            animation = duration
            if curve != nil || animationCurve != nil { animationCurve = curve }
            var appear = ""
            if case let .record(r) = v, let a = r["appear"] { appear = a.text }
            if appear != animationAppear { animationAppear = appear }
        case .offsetX, .offsetY, .scale, .scaleX, .scaleY, .rotation: Style.applyPose(key, v, to: &rare)
        case .colorAnimation:
            let (duration, curve) = LoomCurve.parse(v)
            colorCurve = duration > 0 ? (curve ?? LoomCurve(kind: .timing("default"), duration: duration, delay: 0)) : nil
        case .contentTransition:
            let name = v.text
            if !name.isEmpty || !contentTransition.isEmpty { contentTransition = name }
        case .placeholderLines: placeholderLines = max(0, v.asInt ?? 1)
        case .rich: rich = v
        case .blobs: blobs = v
        case .glassWave: glassWave = v
        case .glassGroup: glassGroup = v == .null || v == .bool(false) ? -1 : max(0, Style.finite(v) ?? 0)
        case .linear: linear = v
        case .playback: playback = v
        case .id: id = v.text
        case .accessibilityLabel: accessibilityLabel = v.text
        case .accessibilityRole: accessibilityRole = v.text
        case .accessibilityValue: accessibilityValue = v
        case .accessibilityHelp: accessibilityHelp = v.text
        case .accessibilitySelected: accessibilitySelected = v == .null ? nil : v.isTruthy
        case .accessibilityUnclippedFrame: accessibilityUnclippedFrame = v.isTruthy
        case .keyframes: keyframes = LoomKeyframes.parse(v)
        case .matchedGeometry: matchedGeometry = v.text
        case .transition:
            transition = v.text
            if !LoomExitLifting.used, transition.utf8.contains(UInt8(ascii: "+")), transition.contains("+lift") { LoomExitLifting.used = true }
        case .zIndex: zIndex = max(-1000, min(1000, v.asDouble ?? 0))
        case .aspect: aspect = Style.finite(v)
        case .strikethrough: strikethrough = v.isTruthy
        case .underline: underline = v.isTruthy
        case .strikeStyle: legacyStrike = v.asString == "legacy"
        case .selectable:
            selectable = v.isTruthy
            selectWhole = v.asString == "all"
        case .priority: priority = Style.finite(v) ?? 0
        case .disabled: disabled = v.isTruthy
        case .pressColor: pressColor = ColorRef(v)
        case .tapOnPress: tapOnPress = v.isTruthy
        case .moveDisabled: moveDisabled = v.isTruthy
        case .pressScale: pressScale = Style.finite(v) ?? 1
        case .hoverColor: hoverColor = ColorRef(v)
        case .ripple: ripple = ColorRef(v)
        case .pressOpacity: pressOpacity = Style.finite(v) ?? 0.6
        case .justify: justify = v.text
        case .markdown:
            switch v {
            case let .bool(on):
                markdown = on ? "semibold" : ""
                markdownInk = nil
                markdownLink = ""
                markdownLinkInk = nil
            case let .record(r):
                markdown = r["links"]?.isTruthy == true ? "links" : r["weight"].map { $0.text } ?? "semibold"
                markdownInk = r["color"].flatMap(ColorRef.init)
                markdownLink = r["link"].map { $0.text } ?? ""
                markdownLinkInk = r["linkColor"].flatMap(ColorRef.init)
            default:
                markdown = v.text
                markdownInk = nil
                markdownLink = ""
                markdownLinkInk = nil
            }
        case .steps: steps = v
        case .markers: markers = v
        case .gradient: gradient = v
        case .shadowStyle: shadowStyle = v
        case .blur: blur = Style.finite(v) ?? 0
        case .alphaMorphology: alphaMorphology = v
        case .pointerTransform: pointerTransform = v
        case .rotation3D: rotation3D = v
        case .mask: mask = v
        case .pathData: pathData = v.text
        case .particles: particles = v
        case .replicate: replicate = v
        case .transform: transform = v
        case .anchor: anchor = v
        case .blend: blend = v.text
        case .sampling: sampling = v.text
        case .pixelSnap: fractionalFrame = v == .bool(false)
        case .layoutDirection: layoutDirection = Style.direction(v)
        case .flipsForRightToLeft: flipsForRightToLeft = v == .null ? false : v.isTruthy
        case .backdrop: backdrop = v
        case .stroke: stroke = v
        case .dash: dash = v
        case .lineCap: lineCap = v.text
        case .lineJoin: lineJoin = v.text
        case .fillRule: fillRule = v.text
        case .speed: speed = Style.finite(v) ?? 1
        case .timeOffset: timeOffset = Style.finite(v) ?? 0
        case .beginTime: beginTime = Style.finite(v) ?? 0
        case .scrub:
            switch v {
            case .null: scrub = nil
            case let .record(r): scrub = (r["by"] ?? r["value"]).flatMap(Style.length) ?? 0
            default: scrub = Style.finite(v) ?? 0
            }
        case .maskContent: maskContent = v.isTruthy
        case .preventsCapture: preventsCapture = v.isTruthy
        case .backface: hidesBackface = v == .null ? false : !v.isTruthy
        case .cube: cube = v
        case .compact: compact = v.isTruthy
        case .overlapping: overlapping = v.isTruthy
        case .fit: fit = v.isTruthy
        case .glassSize: glassSize = v.asString ?? ""
        case .progress:
            if case let .record(options) = v, let value = options["value"]?.asDouble {
                progress = value
                progressUpdateID = options["updateID"]?.asInt
                finishRingFadeOnUpdate = options["finishFadeOnUpdate"] == .bool(true)
            } else {
                progress = v.asDouble
                if progressUpdateID != nil { progressUpdateID = nil }
                if finishRingFadeOnUpdate { finishRingFadeOnUpdate = false }
            }
        case .pager: pager = v.isTruthy
        case .elastic: elastic = LoomElastic(v)
        case .position: position = v == .null ? nil : v.asDouble.flatMap { $0.isFinite ? $0 : nil }
        case .lineWidth: lineWidth = v.asCoordinate
        case .knob: knob = Style.finite(v).flatMap { $0 > 0 ? CGFloat($0) : nil }
        case .origin: origin = Style.finite(v).map { Double($0) }
        case .step: step = Style.number(v)
        case .accessibilityAction:
            if let names = v.asList {
                accessibilityActions = names.map { $0.text }
                accessibilityAction = accessibilityActions.first ?? ""
            } else {
                if !accessibilityActions.isEmpty { accessibilityActions = [] }
                accessibilityAction = v.text
            }
        case .twist: twist = v.isTruthy
        case .clockwise: clockwise = v.isTruthy
        case .vertical: vertical = v.isTruthy
        case .cancelIcon: cancelIcon = v.asString ?? ""
        case .iconOffset:
            let l = v.asList ?? []
            iconOffset = CGPoint(x: l.first?.asCoordinate ?? 0, y: l.dropFirst().first?.asCoordinate ?? 0)
        case .inset: inset = v.asCoordinate ?? 0
        case .cutout: cutout = v.isTruthy
        case .animated: animated = v.isTruthy
        case .force: force = v.isTruthy
        case .loading: loading = v.isTruthy
        case .badge:
            let l = (v.asList ?? []).map { $0.asCoordinate ?? 0 }
            badge = l.count == 4 ? CGRect(x: l[0], y: l[1], width: l[2], height: l[3]) : nil
        case .ceilShares: ceilShares = v.isTruthy
        case .aboveNatives:
            if case let .record(r) = v {
                aboveNatives = r["value"]?.isTruthy ?? true
                aboveNativesInScroll = aboveNatives && (r["inScroll"]?.isTruthy ?? false)
            } else {
                aboveNatives = v.isTruthy
                if aboveNativesInScroll { aboveNativesInScroll = false }
            }
        case .belowNatives: belowNatives = v.isTruthy
        case .scrollIndicators: scrollIndicators = v == .null || v.isTruthy
        case .bendsBottom: bendsBottom = v.isTruthy
        case .yieldsToControls: yieldsToControls = v.isTruthy
        case .takesFocus: declinesFocus = v != .null && !v.isTruthy
        case .dragThreshold: dragThreshold = Style.finite(v).map { max(0, $0) }
        case .longPressDelay: longPressDelay = Style.finite(v).map { min(10, max(0, Double($0))) }
        case .focusable: skipsTab = v != .null && !v.isTruthy
        case .busy: if v.isTruthy || busy { busy = v.isTruthy }
        case .hitThrough: hitThrough = v.isTruthy
        case .grayscale: if v.isTruthy || linearGray { linearGray = v.isTruthy }
        case .greyTint: if v.isTruthy || greyTint { greyTint = v.isTruthy }
        case .caretColor: if v != .null || caretColor != nil { caretColor = ColorRef(v) }
        case .morphRadius:
            let next: Value
            switch v {
            case .null: next = .bool(true)
            case .int, .double: next = .double(max(0, v.asDouble ?? 0))
            default: next = .bool(v.isTruthy)
            }
            if next != .bool(false) || morphRadius != .null { morphRadius = next == .bool(false) ? .null : next }
        case .windowPointerPress: if v == .null || v.isTruthy || windowPointerPress { windowPointerPress = v == .null || v.isTruthy }
        case .renderingMode: if v == .string("original") || originalColors { originalColors = v == .string("original") }
        case .holdsFirst:
            let holds = v == .null || v.isTruthy
            if holds || holdsFirst { holdsFirst = holds }
        case .hitShape: if v == .string("circle") || roundHit { roundHit = v == .string("circle") }
        case .alignsOverflow: alignsOverflow = v.isTruthy
        case .stripWheel:
            stripWheel = v.isTruthy
            stripPassesWheel = v.asString == "pass"
        case .blocksPaging: blocksPaging = v.isTruthy
        case .swallowsScroll: swallowsScroll = v.isTruthy
        case .controlled: controlled = v.isTruthy
        case .scrollBinding: scrollBinding = v.asInt.flatMap { Int32(exactly: $0) }
        case .geometryBinding: geometryBinding = v.asInt.flatMap { Int32(exactly: $0) }
        case .menuPoint: menuPoint = v.isTruthy
        case .tapPoint: tapPoint = v.isTruthy
        case .hoverPoint: hoverPoint = v.isTruthy
        case .pixelCenter:
            pixelCenter = v.isTruthy
            roundCenter = v.asString == "round"
            roundCenterX = v.asString == "roundX"
            pixelShares = v.asString == "shares"
        case .margin:
            let p = Style.finite(v) ?? 0
            margin = p == 0 ? nil : Insets(top: p, leading: p, bottom: p, trailing: p)
        case .marginH: let p = Style.finite(v) ?? 0; editMargin { $0.leading = p; $0.trailing = p }
        case .marginV: let p = Style.finite(v) ?? 0; editMargin { $0.top = p; $0.bottom = p }
        case .marginTop: let p = Style.finite(v) ?? 0; editMargin { $0.top = p }
        case .marginBottom: let p = Style.finite(v) ?? 0; editMargin { $0.bottom = p }
        case .marginLeading: let p = Style.finite(v) ?? 0; editMargin { $0.leading = p }
        case .marginTrailing: let p = Style.finite(v) ?? 0; editMargin { $0.trailing = p }
        case .lineHeight, .lineHeightPoints:
            fontSet = true
            let n = v.asDouble.map { CGFloat($0) }.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            if key == .lineHeight { font.lineHeightMultiple = n } else { font.lineHeightPoints = n }
        case .corners: corners = v
        case .borderSides: borderSides = v
        case .contentInsets: contentInsets = v
        case .scrollerInsets: scrollerInsets = v
        case .alignSelf: alignSelf = v
        case .rasterize: rasterize = v
        case .svg: break
        case .spans:
            spans = v
            if !rawText.isEmpty { rawText = "" }
        case .contentMode: contentMode = v.text
        case .crossfade:
            var seconds = v
            var hosted = false
            if case let .record(r) = v {
                seconds = r["value"] ?? .null
                hosted = r["hosted"]?.isTruthy ?? false
            }
            switch seconds {
            case .null: crossfade = 0.2
            case let .bool(on): crossfade = on ? 0.2 : 0
            default: crossfade = max(0, seconds.asDouble ?? 0.2)
            }
            if hosted || crossfadesHosted { crossfadesHosted = hosted }
        case .counter:
            if case let .string(mode) = v { counter = mode } else { counter = v.isTruthy ? "numeric" : "" }
        case .counterCount: counterCount = v == .null ? nil : (v.asString ?? v.asInt.map { String($0) })
        case .counterKerned: counterKerned = v.isTruthy
        case .counterReversed: counterReversed = v.isTruthy
        case .roll: roll = v
        case .alongPath: alongPath = v
        case .shader: shader = v
        case .physics: physics = v
        case .body: body = v
        case .joint: joint = v
        case .scene3d: scene3d = v
        case .node3d: node3d = v
        case .panel3d: panel3d = v
        case .game: game = v
        case .sound: sound = v
        case .audio: audio = v
        case .snapshotSource: snapshotSource = v
        case .reveal: reveal = v
        case .loadMore: loadMore = v
        case .firstLineIndent: firstLineIndent = max(0, Style.finite(v) ?? 0)
        case .kerning: kerning = max(-100, min(100, Style.finite(v) ?? 0))
        case .glyphRange: glyphRange = v
        case .truncation:
            switch v.text {
            case "middle": truncation = 1
            case "head", "start": truncation = 2
            case "balance": truncation = 3
            case "clip": truncation = 4
            default: truncation = 0
            }
        case .checkmark: checkmark = v.asString ?? ""
        case .hoverImage: hoverImage = v.text
        case .pressImage: pressImage = v.text
        case .hoverTint: hoverTint = ColorRef(v)
        case .pressTint: pressTint = ColorRef(v)
        case .cursor: cursor = v.text
        case .tooltip: tooltip = v.text
        case .secure: secure = v.isTruthy
        case .smoothFonts: smoothFonts = v.isTruthy
        case .hardEdges: hardEdges = v.isTruthy
        case .hold: hold = v.isTruthy
        case .offTint: offTint = ColorRef(v)
        case .disabledTint: disabledTint = ColorRef(v)
        case .limit: limit = max(0, v.asInt ?? 0)
        case .secretField: secretField = v.text
        case .secretText: secretText = v.text
        case .secretFormat: secretFormat = v.text
        case .allow: allow = v.text
        case .prefix: prefix = v.text
        case .suffix: suffix = v.text
        case .contentType: contentType = v.text
        case .dropKinds: dropKinds = DropKinds.parse(v)
        case .chartType: chartType = v.text
        case .series: series = v
        case .axisX: axisX = v
        case .chartRange: chartRange = v
        case .chartVisible: chartVisible = v
        case .chartOptions: chartOptions = v
        case .onAppear, .onDisappear, .onFlight: break
        case .flightSource: flightSource = v.text
        case .flightTarget: flightTarget = v
        case .rowPin: rowPin = v
        case .scrollPath: scrollPath = v
        case .embedState: embedState = v
        case .symbol: symbol = v
        case .changeOf, .onChangeOf: break
        case .onTap, .onChange, .onMenu, .onLink, .onTextAction, .onDrag, .onMove, .onLongPress, .onSwipe, .onHover, .onRemove, .onScrub, .onAccessibilityAction, .onAccessibilityPress, .onAccessibilityAdjust, .onReveal, .binding, .condition, .items, .key, .rowHeight, .sticky, .section, .onDrop, .onDropHover, .onPage, .onDoubleTap, .onMagnify, .onRotate, .onPress, .onScroll, .onLook, .onFocus, .onZoom, .onZoomOut: break
        }
    }
}

public enum DropKinds {
    public static let files: UInt8 = 1
    public static let image: UInt8 = 2
    public static let text: UInt8 = 4
    public static let all: UInt8 = 7
    public static let names: [(String, UInt8)] = [("files", files), ("image", image), ("text", text)]

    public static func parse(_ v: Value) -> UInt8 {
        var names: [String] = []
        switch v {
        case let .list(items): names = items.compactMap { $0.asString }
        case let .string(s): names = s.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
        default: return all
        }
        var mask: UInt8 = 0
        for n in names {
            switch n {
            case "files", "file": mask |= files
            case "image", "images": mask |= image
            case "text", "string": mask |= text
            default: break
            }
        }
        return mask == 0 ? all : mask
    }

    public static func list(_ mask: UInt8) -> Value {
        .list(names.filter { mask & $0.1 != 0 }.map { .string($0.0) })
    }
}

public enum LoomElastic: UInt8, Hashable {
    case both, top, bottom, none

    public init(_ v: Value) {
        switch v {
        case .bool(let on): self = on ? .both : .none
        case .null: self = .both
        default:
            switch v.text {
            case "none", "false", "off": self = .none
            case "top", "leading": self = .top
            case "bottom", "trailing": self = .bottom
            default: self = .both
            }
        }
    }

    public var top: Bool { self == .both || self == .top }
    public var bottom: Bool { self == .both || self == .bottom }
}

public enum LoomExitLifting {
    public static var used = false
}
