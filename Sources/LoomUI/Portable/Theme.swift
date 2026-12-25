import Foundation
import LoomCore
@_exported import enum LoomCore.LoomWallpaperMode
import LoomGeometry

extension LoomColorFilter {
    public func apply(_ color: LoomColor) -> LoomColor {
        guard !isIdentity, let c = LoomTheme.srgbComponents(color) else { return color }
        let filtered = apply(c).map { CGFloat($0) }
        return LoomColor.loomSRGB(red: filtered[0], green: filtered[1], blue: filtered[2], alpha: filtered[3])
    }
}

public typealias FontSize = CGFloat

public extension FontSize {
    static let small: CGFloat = LoomThemeFontPlan.small
    static let short: CGFloat = LoomThemeFontPlan.short
    static let text: CGFloat = LoomThemeFontPlan.text
    static let title: CGFloat = LoomThemeFontPlan.title
    static let header: CGFloat = LoomThemeFontPlan.header
    static let huge: CGFloat = LoomThemeFontPlan.huge
}

public extension LoomFont {
    static func themed(_ size: FontSize, weight: LoomFontWeight, italic: Bool = false) -> LoomFont { LoomFontFamily.current.font(size, weight: weight, italic: italic) }
    static func normal(_ size: FontSize) -> LoomFont { LoomFontFamily.current.normal(size) }
    static func normalMonospaced(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .regular) }
    static func light(_ size: FontSize) -> LoomFont { LoomFontFamily.current.font(size, weight: .light) }
    static func italic(_ size: FontSize) -> LoomFont { LoomFontFamily.current.font(size, weight: .regular, italic: true) }
    static func boldItalic(_ size: FontSize) -> LoomFont { LoomFontFamily.current.font(size, weight: .medium, italic: true) }
    static func italicMonospace(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .regular, italic: true) }
    static func semiboldItalicMonospace(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .semibold, italic: true) }
    static func semiboldMonospace(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .semibold) }
    static func avatar(_ size: FontSize) -> LoomFont {
        if #available(macOS 10.15, *) { return LoomFontFamily.rounded.font(size, weight: .bold) }
        return LoomFont.named(LoomThemeFontPlan.roundedAvatarPostScript, size: size) ?? .systemFont(ofSize: size, weight: .heavy)
    }
    static func digits(_ size: FontSize, weight: LoomFontWeight = .regular) -> LoomFont { LoomFontFamily.current.digits(size, weight: weight) }
    static func serif(_ size: FontSize, weight: LoomFontWeight = .regular, italic: Bool = false) -> LoomFont {
        LoomFontFamily.serif.font(size, weight: weight, italic: italic)
    }
    static func medium(_ size: FontSize) -> LoomFont { LoomFontFamily.current.medium(size) }
    static func semibold(_ size: FontSize) -> LoomFont { LoomFontFamily.current.bold(size) }
    static func bold(_ size: FontSize) -> LoomFont { LoomFontFamily.current.bold(size) }
    static func code(_ size: FontSize) -> LoomFont { LoomFontFamily.monospaced.font(size, weight: .medium) }
}

public struct LoomFontFamily: Hashable {
    public let id: String
    private let text: (CGFloat, LoomFontWeight, Bool) -> LoomFont
    private let tabular: ((CGFloat, LoomFontWeight) -> LoomFont)?

    public init(id: String, font: @escaping (_ size: CGFloat, _ weight: LoomFontWeight, _ italic: Bool) -> LoomFont,
                digits: ((_ size: CGFloat, _ weight: LoomFontWeight) -> LoomFont)? = nil) {
        self.id = id
        self.text = font
        self.tabular = digits
    }

    public static let system = LoomFontFamily(id: "system", font: { size, weight, italic in
        styled(.systemFont(ofSize: size, weight: weight), italic: italic)
    }, digits: { .monospacedDigitSystemFont(ofSize: $0, weight: $1) })

    public static let rounded = designed("rounded")
    public static let serif = designed("serif")
    public static let monospaced = designed("monospaced")

    private static func designed(_ design: String) -> Self {
        Self(id: design, font: { size, weight, italic in
            let base = LoomFont.systemFont(ofSize: size, weight: weight)
            if LoomThemeFontPlan.isMonospacedDesign(design) { return styled(.loomMonospaced(ofSize: size, weight: weight), italic: italic) }
            let face = styled(base.designed(design, size: size), italic: italic)
            return LoomThemeFontPlan.shouldFallbackToBaseItalic(italic: italic, hasItalicDescriptor: face.hasItalicDescriptor) ? styled(base, italic: true) : face
        })
    }

    private static func styled(_ font: LoomFont, italic: Bool) -> LoomFont {
        italic ? font.italicized() : font
    }

    public init(id: String, postScriptName: String, styles: [(LoomFontWeight, String)]) {
        self.init(id: id, font: { size, weight, italic in
            LoomFont.named(LoomThemeFonts.faceName(postScriptName, styles: styles, weight: weight, italic: italic), size: size)
                ?? Self.system.font(size, weight: weight, italic: italic)
        })
    }

    public func font(_ size: CGFloat, weight: LoomFontWeight, italic: Bool = false) -> LoomFont {
        text(size, weight, italic)
    }

    public func normal(_ size: CGFloat) -> LoomFont { font(size, weight: .regular) }
    public func medium(_ size: CGFloat) -> LoomFont { font(size, weight: .medium) }
    public func bold(_ size: CGFloat) -> LoomFont { font(size, weight: .semibold) }

    private static let currentLock = NSLock()
    private static var storedCurrent = LoomFontFamily.system

    public static var current: LoomFontFamily {
        get {
            currentLock.lock()
            defer { currentLock.unlock() }
            return storedCurrent
        }
        set {
            currentLock.lock()
            storedCurrent = newValue
            currentLock.unlock()
        }
    }

    public func digits(_ size: CGFloat, weight: LoomFontWeight) -> LoomFont {
        tabular?(size, weight) ?? text(size, weight, false).featured("tnum", size: size)
    }

    public static func == (lhs: LoomFontFamily, rhs: LoomFontFamily) -> Bool { lhs.id == rhs.id }

    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public struct LoomTheme {
    public var colors: [String: LoomColor] {
        didSet { refreshIdentity() }
    }
    public var fontSizes: [String: (CGFloat, String)] {
        didSet { refreshIdentity() }
    }
    public var nativeFonts: [String: LoomFont] = [:] {
        didSet { refreshIdentity() }
    }
    public var fontFamily: LoomFontFamily? {
        didSet { refreshIdentity() }
    }
    public var isDark: Bool {
        didSet { refreshIdentity() }
    }
    public var colorFilter: LoomColorFilter? {
        didSet {
            if colorFilter?.isIdentity == true { colorFilter = nil }
            refreshIdentity()
        }
    }
    public private(set) var identity: Int
    private var holdsIdentity = false
    public var symbolsOnly = false
    public var images: ((String) -> LoomPixelImage?)?
    var contextImages: [String: LoomPixelImage]?
    public var icons: LoomIconSet?
    public var imageScale: CGFloat? = nil
    public var compactSegmentStyle: LoomCompactSegmentStyle?
    public var prefetchImages: (([String]) -> Void)?
    public var wallpaper: LoomWallpaperMode?
    public var wallpaperPhase = 0
    public var wallpaperProvider: (() -> (mode: LoomWallpaperMode?, phase: Int))?
    @_spi(LoomDesktop) public var currentWallpaper: (mode: LoomWallpaperMode?, phase: Int) { wallpaperProvider?() ?? (wallpaper, wallpaperPhase) }
    public var hostTextContentFilter: LoomHostTextContentFilter?

    public init(colors: [String: LoomColor], fontSizes: [String: (CGFloat, String)]? = nil, isDark: Bool, images: ((String) -> LoomPixelImage?)? = nil) {
        self.colors = colors
        self.fontSizes = fontSizes ?? LoomThemeFonts.styles
        self.isDark = isDark
        self.images = images
        self.identity = LoomTheme.identity(colors, self.fontSizes, [:], isDark, nil, nil)
    }

    private mutating func refreshIdentity() {
        guard !holdsIdentity else { return }
        identity = LoomTheme.identity(colors, fontSizes, nativeFonts, isDark, colorFilter, fontFamily)
    }

    mutating func restyle(colors: [String: LoomColor], fontSizes: [String: (CGFloat, String)], nativeFonts: [String: LoomFont], identity: Int) {
        holdsIdentity = true
        self.colors = colors
        self.fontSizes = fontSizes
        self.nativeFonts = nativeFonts
        holdsIdentity = false
        self.identity = identity
    }

    static func identity(_ colors: [String: LoomColor], _ fonts: [String: (CGFloat, String)], _ nativeFonts: [String: LoomFont], _ dark: Bool, _ filter: LoomColorFilter?, _ family: LoomFontFamily?) -> Int {
        LoomThemeIdentity.hash(colors: colors, fontSizes: fonts, nativeFonts: nativeFonts, isDark: dark, filter: filter, family: family) { ($0.numberOfComponents, $0.components ?? []) }
    }

    public func samePalette(_ other: LoomTheme) -> Bool { looksLike(other) }

    func resolvedImageScale(fallback: CGFloat) -> CGFloat {
        max(1, imageScale ?? fallback)
    }

    public func sameFonts(_ other: LoomTheme) -> Bool {
        nativeFonts == other.nativeFonts && fontFamily == other.fontFamily && LoomThemeIdentity.sameSizes(fontSizes, other.fontSizes)
    }

    private static let literals = LoomThemeColorTable<UInt32, LoomColor>()
    private static let fades = LoomThemeColorTable<LoomColor, LoomColor>()

    public static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> LoomColor {
        literals.color(hex, alpha: alpha) { LoomColor.loomRGB(hex, alpha) }
    }

    static func faded(_ color: LoomColor, to alpha: CGFloat) -> LoomColor {
        fades.color(color, alpha: alpha) { color.copy(alpha: alpha) ?? color }
    }

    public static let light = LoomTheme(colors: [
        "text": rgb(0x000000), "secondary": rgb(0x8e8e93), "muted": rgb(0x6e6e73), "accent": rgb(0x2481cc), "accentText": rgb(0xffffff),
        "background": rgb(0xffffff), "groupedBackground": rgb(0xf4f4f5), "surface": rgb(0xf4f4f5), "card": rgb(0xffffff), "separator": rgb(0xe3e3e8),
        "red": rgb(0xff3b30), "green": rgb(0x34c759), "orange": rgb(0xff9500), "blue": rgb(0x007aff), "yellow": rgb(0xffcc00),
        "purple": rgb(0xaf52de), "pink": rgb(0xff2d55), "gray": rgb(0x8e8e93), "teal": rgb(0x30b0c7), "indigo": rgb(0x5856d6),
        "white": rgb(0xffffff), "black": rgb(0x000000), "clear": rgb(0, 0), "track": rgb(0xe5e5ea), "overlay": rgb(0x000000, 0.4),
    ].merging(systemColors(dark: false)) { $1 }, isDark: false)

    public static let dark = LoomTheme(colors: [
        "text": rgb(0xffffff), "secondary": rgb(0x8e8e93), "muted": rgb(0x98989d), "accent": rgb(0x3e88f7), "accentText": rgb(0xffffff),
        "background": rgb(0x1c1c1e), "groupedBackground": rgb(0x1c1c1e), "surface": rgb(0x2c2c2e), "card": rgb(0x242426), "separator": rgb(0x3a3a3c),
        "red": rgb(0xff453a), "green": rgb(0x30d158), "orange": rgb(0xff9f0a), "blue": rgb(0x0a84ff), "yellow": rgb(0xffd60a),
        "purple": rgb(0xbf5af2), "pink": rgb(0xff375f), "gray": rgb(0x8e8e93), "teal": rgb(0x40c8e0), "indigo": rgb(0x5e5ce6),
        "white": rgb(0xffffff), "black": rgb(0x000000), "clear": rgb(0, 0), "track": rgb(0x3a3a3c), "overlay": rgb(0x000000, 0.6),
    ].merging(systemColors(dark: true)) { $1 }, isDark: true)

    public func color(_ ref: ColorRef?, default d: String) -> LoomColor {
        guard let ref = ref else { return colors[d] ?? LoomTheme.rgb(0) }
        return resolve(ref) ?? colors[d] ?? LoomTheme.rgb(0)
    }

    public func colorOrNil(_ ref: ColorRef?) -> LoomColor? {
        guard let ref = ref else { return nil }
        return resolve(ref)
    }

    func resolve(_ ref: ColorRef) -> LoomColor? {
        if case let .token(token) = ref, let color = colors[token] { return color }
        return LoomThemeColors(colors: colors, isDark: isDark, filter: colorFilter).resolve(ref)
    }

    static func shaded(_ c: LoomColor, _ amount: CGFloat) -> LoomColor? {
        let key = LoomTheme.ShadeKey(color: c, amount: amount)
        if let cached = LoomTheme.shades[key] { return cached }
        let made = LoomTheme.brightness(c, amount)
        if LoomTheme.shades.count > 64 { LoomTheme.shades.removeAll() }
        LoomTheme.shades[key] = made
        return made
    }

    struct ShadeKey: Hashable {
        let color: LoomColor
        let amount: CGFloat
    }

    static var shades: [ShadeKey: LoomColor] = [:]

    static func weight(_ name: String) -> LoomFontWeight {
        LoomFontWeight(named: name)
    }

    public mutating func setNativeRichTruncationInk(_ ink: LoomColor, for style: String) {
        colors[Self.nativeRichTruncationKey(style)] = ink
    }

    func nativeRichTruncationInk(_ style: String) -> ColorRef? {
        let key = Self.nativeRichTruncationKey(style)
        return colors[key].map { _ in .token(key) }
    }

    private static func nativeRichTruncationKey(_ style: String) -> String {
        "nativeRichTruncation." + style
    }

    func nativeFont(_ spec: FontSpec) -> LoomFont? {
        LoomThemeFonts.native(for: spec, in: nativeFonts) { $0.pointSize }
    }

    public func font(_ spec: FontSpec) -> LoomFont {
        if let nativeFont = nativeFont(spec) { return nativeFont }
        let style = LoomThemeFonts.style(for: spec, in: fontSizes)
        let size = style.size
        let weight = LoomTheme.weight(style.weight)
        let font: LoomFont
        switch LoomThemeFonts.source(of: spec) {
        case .digits: font = fontFamily?.digits(size, weight: weight) ?? LoomFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        case .monospaced: font = LoomFont.monospacedSystemFont(ofSize: size, weight: weight)
        case .host: font = LoomTextMetrics.hostFont(size: size, weight: weight) ?? LoomFont.systemFont(ofSize: size, weight: weight)
        case .family: font = fontFamily?.font(size, weight: weight) ?? LoomFont.systemFont(ofSize: size, weight: weight)
        }
        let designed = LoomThemeFonts.design(of: spec).map { font.designed($0, size: size) } ?? font
        guard let features = spec.features else { return designed }
        return designed.featured(features, size: size)
    }
}

private struct LoomThemeColors: LoomColorLookup {
    let colors: [String: LoomColor]
    let isDark: Bool
    let filter: LoomColorFilter?

    func named(_ token: String) -> LoomColor? { colors[token] }

    func literal(_ rgba: UInt32) -> LoomColor {
        let color = LoomTheme.rgb(rgba >> 8, CGFloat(rgba & 0xff) / 255)
        return filter?.apply(color) ?? color
    }

    func faded(_ color: LoomColor, by opacity: Double) -> LoomColor { LoomTheme.faded(color, to: color.alpha * CGFloat(opacity)) }
    func opaque(_ color: LoomColor, alpha: Double) -> LoomColor { LoomTheme.faded(color, to: CGFloat(alpha)) }
    func shaded(_ color: LoomColor, by factor: Double) -> LoomColor? { LoomTheme.shaded(color, CGFloat(factor)) }

    func mixed(_ from: LoomColor, _ to: LoomColor, at fraction: Double) -> LoomColor? {
        guard let a = LoomTheme.srgbComponents(from), let b = LoomTheme.srgbComponents(to) else { return nil }
        let c = ColorRef.mixedComponents(a, b, fraction).map { CGFloat($0) }
        return LoomColor.loomSRGB(red: c[0], green: c[1], blue: c[2], alpha: c[3])
    }

    func blended(_ from: LoomColor, _ to: LoomColor, at fraction: Double) -> LoomColor? { LoomTheme.mixed(from, to, CGFloat(fraction)) }

    func blendedHSB(_ from: LoomColor, _ to: LoomColor, at fraction: Double) -> LoomColor? {
        guard let a = LoomTheme.srgbComponents(from), let b = LoomTheme.srgbComponents(to) else { return nil }
        return LoomTheme.mixedHSB(a, b, fraction)
    }
}

extension LoomTheme: LoomThemePalette {}

public final class LoomThemeStyle {
    private typealias Plan = LoomThemeStylePlan<LoomColor, LoomFont, LoomFontFamily>
    private let plan: Plan

    public var colors: [String: LoomColor] { plan.colors }
    public var fontSizes: [String: CGFloat] { plan.fontSizes }

    public init(colors: [String: LoomColor] = [:], fontSizes: [String: CGFloat] = [:]) {
        plan = Plan(colors: colors, fontSizes: fontSizes)
    }

    public var isEmpty: Bool { plan.isEmpty }
    var computations: Int { plan.computations }

    public func apply(to theme: inout LoomTheme) {
        guard !isEmpty else { return }
        let base = Plan.Base(colors: theme.colors, fontSizes: theme.fontSizes, nativeFonts: theme.nativeFonts, identity: theme.identity,
                             isDark: theme.isDark, colorFilter: theme.colorFilter, fontFamily: theme.fontFamily)
        let result = plan.resolve(base, identity: LoomTheme.identity)
        theme.restyle(colors: result.colors, fontSizes: result.fontSizes, nativeFonts: result.nativeFonts, identity: result.identity)
    }
}

extension LoomTheme {
    public static func usesDocumentTokens(_ meta: LoomRecord) -> Bool {
        meta["tokens"] != nil || meta["tokensState"]?.asString != nil
    }

    public func applyingDocumentTokens(_ meta: LoomRecord, state: Value? = nil) -> LoomTheme {
        let overrides = ColorRef.tokenOverrides(in: [meta["tokens"], state])
        guard !overrides.isEmpty else { return self }
        var colors = self.colors
        for (name, ref) in overrides {
            if let color = colorOrNil(ref) { colors[name] = color }
        }
        guard colors != self.colors else { return self }
        var theme = self
        theme.colors = colors
        return theme
    }
}
