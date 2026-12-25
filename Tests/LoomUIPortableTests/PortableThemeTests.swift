import XCTest
@testable import LoomCore
@testable import LoomUI

final class PortableThemeTests: XCTestCase {
    private func parts(_ color: LoomColor?) -> [Double] { color.flatMap { LoomTheme.srgbComponents($0) } ?? [] }

    private func assertColor(_ color: LoomColor?, _ expected: [Double], accuracy: Double = 0.002, line: UInt = #line) {
        let actual = parts(color)
        XCTAssertEqual(actual.count, expected.count, line: line)
        for (a, b) in zip(actual, expected) { XCTAssertEqual(a, b, accuracy: accuracy, line: line) }
    }

    private func hex(_ value: UInt32, _ alpha: Double = 1) -> [Double] {
        [Double(value >> 16 & 0xff) / 255, Double(value >> 8 & 0xff) / 255, Double(value & 0xff) / 255, alpha]
    }

    func testResolvesTokensLiteralsAndThemedColors() {
        assertColor(LoomTheme.light.color(.token("accent"), default: "text"), hex(0x2481cc))
        assertColor(LoomTheme.dark.color(.themed(.token("red"), .rgba(0x11223380)), default: "text"), hex(0x112233, 128.0 / 255))
        assertColor(LoomTheme.light.color(.token("missing"), default: "white"), [1, 1, 1, 1])
        XCTAssertNil(LoomTheme.light.colorOrNil(.token("missing")))
        assertColor(LoomTheme.light.colorOrNil(.alpha(.rgba(0xff000080), 0.5)), [1, 0, 0, 0.25])
        assertColor(LoomTheme.light.colorOrNil(.fixed(.rgba(0xff000080), 0.5)), [1, 0, 0, 0.5])
    }

    func testTheThemesOfDayAndNightHaveTheDefaultColours() {
        for (theme, dark) in [(LoomTheme.light, false), (.dark, true)] {
            XCTAssertEqual(theme.isDark, dark)
            let colors = LoomThemeDefaults.colors(dark: dark)
            XCTAssertEqual(Set(theme.colors.keys), Set(colors.keys))
            for (name, value) in colors where LoomThemeDefaults.systemNames[name] == nil { assertColor(theme.colors[name], hex(value >> 8, Double(value & 0xff) / 255)) }
        }
    }

    func testShadesAndMixesOfTokensUseTheSharedColourMath() {
        for (text, rgb, alpha) in [
            ("red.darker", 0xd93229, 1), ("accent+clear~0.5", 0x2481cc, 0.5), ("black+white@0.5~0.5", 0x555555, 0.75),
            ("mix(red,blue,0.25)", 0xcd486f, 1), ("mixhsb(red,blue,0.5)", 0xda45ff, 1),
        ] as [(String, UInt32, Double)] {
            assertColor(LoomTheme.light.colorOrNil(ColorRef(string: text)), hex(rgb, alpha), accuracy: 0.01)
        }
    }

    func testColorFilterAppliesToLiterals() {
        var theme = LoomTheme.light
        theme.colorFilter = LoomColorFilter(saturation: 0)
        assertColor(theme.colorOrNil(.rgba(0xff0000ff)), [0.299, 0.299, 0.299, 1])
        theme.colorFilter = LoomColorFilter()
        XCTAssertNil(theme.colorFilter)
    }

    func testDocumentTokensReplaceColorsAndChangeIdentity() {
        let theme = LoomTheme.light.applyingDocumentTokens(["tokens": .record(["accent": .string("#102030")])])
        assertColor(theme.colorOrNil(.token("accent")), hex(0x102030))
        XCTAssertNotEqual(theme.identity, LoomTheme.light.identity)
        XCTAssertFalse(theme.samePalette(.light))
        XCTAssertTrue(LoomTheme.light.samePalette(.light))
    }

    func testStyleOverridesSizesAndKeepsWeights() {
        var theme = LoomTheme.light
        LoomThemeStyle(colors: ["accent": LoomTheme.rgb(0x010203)], fontSizes: ["body": 21]).apply(to: &theme)
        XCTAssertEqual(theme.font(FontSpec(style: "body")).pointSize, 21)
        XCTAssertEqual(theme.fontSizes["body"]?.1, "regular")
        assertColor(theme.colorOrNil(.token("accent")), hex(0x010203))
    }

    func testFontsFollowStyleWeightAndDesign() {
        let headline = LoomTheme.light.font(FontSpec(style: "headline"))
        XCTAssertEqual(headline.pointSize, 15)
        XCTAssertTrue(headline.isBold)
        XCTAssertTrue(LoomTheme.light.font(FontSpec(style: "body", size: 17, monospaced: true)).isMonospaced)
        XCTAssertTrue(LoomFontFamily.system.font(13, weight: .regular, italic: true).isItalic)
        XCTAssertGreaterThan(headline.ascender, headline.capHeight)
        XCTAssertGreaterThan(headline.capHeight, headline.xHeight)
        XCTAssertLessThan(headline.descender, 0)
    }

    func testBoldItalicTextIsAsBoldAsBoldText() {
        let boldItalic = LoomFont.boldItalic(13)
        XCTAssertTrue(boldItalic.isItalic)
        #if canImport(AppKit)
        XCTAssertEqual(boldItalic, LoomFontFamily.current.font(13, weight: .medium, italic: true))
        #else
        XCTAssertEqual(boldItalic, LoomFontFamily.current.font(13, weight: .semibold, italic: true))
        XCTAssertEqual(boldItalic.isBold, LoomFont.bold(13).isBold)
        #endif
    }

    func testHostFontsServeTheAppDesignAndBumpTheRevision() {
        let before = LoomTextMetrics.fontsRevision
        LoomTextMetrics.setHostFonts({ size, weight in LoomFont.systemFont(ofSize: size + 1, weight: weight) })
        defer { LoomTextMetrics.setHostFonts(nil) }
        XCTAssertEqual(LoomTextMetrics.fontsRevision, before + 1)
        XCTAssertEqual(LoomTheme.light.font(FontSpec(size: 13, design: FontSpec.designCode(.string("app")))).pointSize, 14)
    }

    #if !canImport(CoreGraphics)
    private final class Backend: LoomPictureBackend {
        var asked: [LoomVectorPicture] = []

        func image(of picture: LoomVectorPicture) -> LoomPixelImage? {
            asked.append(picture)
            let width = Int(picture.size.width * picture.scale), height = Int(picture.size.height * picture.scale)
            return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](repeating: 0, count: width * height * 4))
        }
    }

    private final class Symbols: LoomPictureBackend {
        var asked: [LoomSymbolPicture] = []

        func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }

        func image(of symbol: LoomSymbolPicture) -> LoomImage? {
            asked.append(symbol)
            guard symbol.name == "lock.fill" else { return nil }
            let width = Int((symbol.size * symbol.scale).rounded(.up)), height = width * 2
            return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: (0 ..< width * height).flatMap { _ in [0, 0, 0, 255] as [UInt8] }).map { LoomImage($0, size: CGSize(width: symbol.size, height: symbol.size * 2)) }
        }
    }

    func testASymbolHasItsOwnSizeAndIsDrawnAtTheScaleItIsShownWith() throws {
        XCTAssertNil(LoomImage(symbol: "lock.fill", size: 5, weight: .bold))
        let backend = Symbols()
        LoomPictureBackends.current = backend
        defer { LoomPictureBackends.current = nil }
        XCTAssertNil(LoomImage(symbol: "no.such.symbol", size: 5, weight: .bold))
        let image = try XCTUnwrap(LoomImage(symbol: "lock.fill", size: 5, weight: .bold))
        XCTAssertEqual(image.size, CGSize(width: 5, height: 10))
        XCTAssertEqual([image.cgImage?.width, image.cgImage(scale: 2)?.width, image.cgImage(scale: 2, size: CGSize(width: 15, height: 30))?.width], [5, 10, 30])
        XCTAssertTrue(backend.asked.dropFirst().allSatisfy { $0.size == 5 && $0.weight == .bold })
        XCTAssertNil(image.vector)
        XCTAssertEqual(LoomImage.Weak(image).image, image)
    }

    func testASymbolTakesTheColorItIsGiven() throws {
        LoomPictureBackends.current = Symbols()
        defer { LoomPictureBackends.current = nil }
        let image = try XCTUnwrap(LoomImage(symbol: "lock.fill", size: 5, weight: .regular)), red = LoomColor(red: 1, green: 0, blue: 0)
        for drawn in [image.image(scale: 2, tint: red), image.precomposed(red, scale: 2)] {
            let drawn = try XCTUnwrap(drawn)
            XCTAssertEqual([drawn.width, drawn.height], [10, 20])
            XCTAssertEqual(Array(drawn.pixels[0 ..< 4]), [0, 0, 255, 255])
        }
    }

    private final class Fonts: LoomFontSource {
        func metrics(of face: LoomFontFace, size: CGFloat) -> LoomFontMetrics? {
            guard face.name == LoomFontFace.systemName || face.name == "Known" else { return nil }
            var metrics = LoomFontMetrics.system(size: size)
            metrics.ascender = size * 2
            return metrics
        }

        func register(_ file: URL) {}
    }

    func testVectorImagesAskTheHostForPixels() {
        var content = VectorContent()
        content.width = 10
        content.height = 4
        let vector = LoomVector(content)
        guard let image = LoomImage(vector: vector) else { return XCTFail("no image") }
        XCTAssertNil(image.cgImage)
        let backend = Backend()
        LoomPictureBackends.current = backend
        defer { LoomPictureBackends.current = nil }
        XCTAssertEqual(image.cgImage(scale: 2)?.width, 20)
        XCTAssertEqual(backend.asked.first?.size, CGSize(width: 10, height: 4))
        XCTAssertEqual(image.vector, vector)
        XCTAssertEqual(LoomImage.Weak(image).image, image)
    }

    func testFontSourceDecidesMetricsAndKnownNames() {
        XCTAssertNil(LoomFont.named("Known", size: 10))
        LoomFont.source = Fonts()
        defer { LoomFont.source = nil }
        XCTAssertEqual(LoomFont.systemFont(ofSize: 10).ascender, 20)
        XCTAssertEqual(LoomFont.named("Known", size: 10)?.fontName, "Known")
        XCTAssertNil(LoomFont.named("Unknown", size: 10))
    }
    #endif
}
