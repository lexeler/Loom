import LoomCore
import LoomUI
#if canImport(CoreText)
import CoreText
#endif

extension LoomPixelImage {
    static func made(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]) -> LoomPixelImage? {
        LoomBitmap.image(pixels, width: width, height: height, bytesPerRow: bytesPerRow, space: LoomRasterSpace.sRGB)
    }

    #if canImport(CoreGraphics) && LOOM_PORTABLE
    var pixels: [UInt8] {
        guard let rows = LoomBitmap.packedRows(self) else { return [] }
        let row = width * 4, gap = bytesPerRow - row
        guard gap > 0 else { return rows }
        return (0 ..< height).flatMap { rows[$0 * row ..< ($0 + 1) * row] + [UInt8](repeating: 0, count: gap) }
    }
    #endif
}

func bytes(of color: LoomColor) -> [UInt8] {
    let parts = LoomTheme.srgbComponents(color) ?? [0, 0, 0, 0]
    return [parts[2], parts[1], parts[0], parts[3]].map { UInt8(($0 * 255).rounded()) }
}

func hasColorGlyphs(_ line: LoomShapedLine) -> Bool {
    #if canImport(CoreText)
    let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
    return runs.contains { LoomFont.attribute((CTRunGetAttributes($0) as NSDictionary)[kCTFontAttributeName]).map { CTFontGetSymbolicTraits($0).contains(.traitColorGlyphs) } == true }
    #else
    return line.runs.contains { LoomFont.attribute($0.attributes[.font])?.hasColorGlyphs == true }
    #endif
}
