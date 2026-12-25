import Foundation

public enum LoomWallpaperMode: Equatable {
    case color(LoomColor)
    case gradient([LoomColor], rotation: CGFloat)
    case pattern(LoomPixelImage, size: CGSize, colors: [LoomColor], intensity: CGFloat, rotation: CGFloat)

    public static func == (a: LoomWallpaperMode, b: LoomWallpaperMode) -> Bool {
        switch (a, b) {
        case let (.color(x), .color(y)): return x == y
        case let (.gradient(x, r1), .gradient(y, r2)): return x == y && r1 == r2
        case let (.pattern(i1, s1, c1, n1, r1), .pattern(i2, s2, c2, n2, r2)): return i1 === i2 && s1 == s2 && c1 == c2 && n1 == n2 && r1 == r2
        default: return false
        }
    }
}

public struct LoomWallpaperPlan {
    public let themeColors: [LoomColor]?
    public let themePicture: LoomPixelImage?
    public let items: [Value]
    public let fallback: String
    public let patternName: String
    public let pattern: LoomWallpaperPatternArgs
    public let phase: Int
    public let rotation: CGFloat

    public init?(_ record: LoomRecord, isDark: Bool, theme: () -> (mode: LoomWallpaperMode?, phase: Int)) {
        guard record["type"]?.text == "wallpaper" else { return nil }
        var colors: [LoomColor]?, picture: LoomPixelImage?, size: CGSize?, themePhase = 0
        var items: [Value] = [], fallback = "clear", name = record["pattern"]?.text ?? ""
        var rotation = record["rotation"]?.asCoordinate ?? 0, intensity = record["intensity"]?.asCoordinate ?? 50
        switch record["colors"] {
        case let .list(list)?:
            items = list
        case nil, .null?:
            let current = theme()
            (themePhase, name) = (current.phase, "")
            switch current.mode {
            case nil: (items, fallback) = (["card"], "background")
            case let .color(c)?: colors = [c]
            case let .gradient(c, r)?: (colors, rotation) = (c, r)
            case let .pattern(i, s, c, n, r)?: (picture, size, colors, intensity, rotation) = (i, s, c, n, r)
            }
        default:
            break
        }
        guard colors != nil || !items.isEmpty || !name.isEmpty else { return nil }
        (themeColors, themePicture, self.items, self.fallback, patternName) = (colors, picture, items, fallback, name)
        pattern = LoomWallpaperPatternArgs(record, size: size, colorCount: colors?.count ?? items.count, intensityValue: intensity, isDark: isDark)
        phase = record["phase"]?.asInt ?? themePhase
        self.rotation = rotation
    }
}
