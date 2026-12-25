public enum LoomThemeDefaults {
    public static let systemNames = ["systemBlue": "blue", "systemTeal": "teal", "systemOrange": "orange", "systemYellow": "yellow"]

    private static let table: [String: (day: UInt32, night: UInt32)] = [
        "text": (0x000000ff, 0xffffffff), "secondary": (0x8e8e93ff, 0x8e8e93ff), "muted": (0x6e6e73ff, 0x98989dff),
        "accent": (0x2481ccff, 0x3e88f7ff), "accentText": (0xffffffff, 0xffffffff),
        "background": (0xffffffff, 0x1c1c1eff), "groupedBackground": (0xf4f4f5ff, 0x1c1c1eff), "surface": (0xf4f4f5ff, 0x2c2c2eff),
        "card": (0xffffffff, 0x242426ff), "separator": (0xe3e3e8ff, 0x3a3a3cff),
        "red": (0xff3b30ff, 0xff453aff), "green": (0x34c759ff, 0x30d158ff), "orange": (0xff9500ff, 0xff9f0aff), "blue": (0x007affff, 0x0a84ffff),
        "yellow": (0xffcc00ff, 0xffd60aff), "purple": (0xaf52deff, 0xbf5af2ff), "pink": (0xff2d55ff, 0xff375fff), "gray": (0x8e8e93ff, 0x8e8e93ff),
        "teal": (0x30b0c7ff, 0x40c8e0ff), "indigo": (0x5856d6ff, 0x5e5ce6ff),
        "white": (0xffffffff, 0xffffffff), "black": (0x000000ff, 0x000000ff), "clear": (0x00000000, 0x00000000),
        "track": (0xe5e5eaff, 0x3a3a3cff), "overlay": (0x00000066, 0x00000099),
    ]

    public static func colors(dark: Bool) -> [String: UInt32] {
        let colors = table.mapValues { dark ? $0.night : $0.day }
        return colors.merging(systemNames.compactMapValues { colors[$0] }) { $1 }
    }
}
