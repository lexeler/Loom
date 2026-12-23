public struct LoomSearchFieldIcons<Image> {
    public let search: Image
    public let clear: Image

    public init<Color>(tint: Color?, gray: Color?, placeholder: Color, themeImage: (String) -> Image?, recolor: (Image, Color) -> Image?, glyph: (LoomSearchFieldIcon, Color) -> Image) {
        let gray = gray ?? placeholder
        let image = themeImage("icon.searchField")
        if let tint {
            search = image.flatMap { recolor($0, tint) } ?? glyph(.magnifier, tint)
        } else {
            search = image ?? glyph(.magnifier, gray)
        }
        clear = Self.clearImage(themeImage: themeImage, glyph: glyph(.clear, gray))
    }

    public static func clearImage(themeImage: (String) -> Image?, glyph: @autoclosure () -> Image) -> Image {
        themeImage("icon.searchClear") ?? glyph()
    }
}
