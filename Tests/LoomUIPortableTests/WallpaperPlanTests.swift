import LoomCore
@_spi(LoomDesktop) import LoomUI
import XCTest

final class WallpaperPlanTests: XCTestCase {
    private let red = LoomTheme.rgb(0xff0000), blue = LoomTheme.rgb(0x0000ff)

    private func image() throws -> LoomPixelImage {
        #if canImport(CoreGraphics)
        return try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        #else
        return try XCTUnwrap(LoomPixelImage(width: 2, height: 2, bytesPerRow: 8, pixels: [UInt8](repeating: 0, count: 16)))
        #endif
    }

    private func plan(_ fields: [String: Value], _ mode: LoomWallpaperMode?, phase: Int = 0, isDark: Bool = false) throws -> LoomWallpaperPlan {
        try XCTUnwrap(LoomWallpaperPlan(LoomRecord(fields.merging(["type": "wallpaper"]) { $1 }), isDark: isDark) { (mode, phase) })
    }

    func testWithoutColorsTheThemeGivesItsColorsRotationAndPhase() throws {
        for colors in [[:], ["colors": .null]] as [[String: Value]] {
            let fields = colors.merging(["rotation": 30, "pattern": "stars"]) { $1 }
            let one = try plan(fields, .color(red), phase: 3), two = try plan(fields, .gradient([red, blue], rotation: 90), phase: 3)
            XCTAssertEqual(one.themeColors, [red])
            XCTAssertEqual(two.themeColors, [red, blue])
            XCTAssertEqual([one.rotation, two.rotation], [30, 90])
            XCTAssertEqual([one.phase, two.phase], [3, 3])
            XCTAssertEqual([one.patternName, two.patternName], ["", ""])
            XCTAssertEqual(try plan(fields.merging(["phase": 5]) { $1 }, .color(red), phase: 3).phase, 5)
        }
    }

    func testAPatternOfTheThemeKeepsItsSizeAndIntensity() throws {
        let image = try image(), size = CGSize(width: 100, height: 200)
        let mode = LoomWallpaperMode.pattern(image, size: size, colors: [red, blue], intensity: -40, rotation: 45)
        let light = try plan(["intensity": 90, "rotation": 30], mode)
        XCTAssertTrue(light.themePicture === image)
        XCTAssertEqual(light.themeColors, [red, blue])
        XCTAssertEqual(light.rotation, 45)
        XCTAssertEqual(light.pattern, LoomWallpaperPatternArgs(size: size, tiled: true, blend: true, opacity: 0.4, fromBottom: true))
        XCTAssertEqual(try plan([:], mode, isDark: true).pattern, LoomWallpaperPatternArgs(size: size, tiled: true, blend: false, opacity: 1, fromBottom: true))
        XCTAssertEqual(try plan(["patternSize": .list([30, 60])], mode).pattern.size, CGSize(width: 30, height: 60))
        let photo = try plan([:], .pattern(image, size: size, colors: [], intensity: 50, rotation: 0))
        XCTAssertEqual(photo.themeColors, [])
        XCTAssertEqual(photo.pattern, LoomWallpaperPatternArgs(size: size, tiled: false, blend: false, opacity: 1, fromBottom: false))
    }

    func testAThemeWithoutAWallpaperGivesItsCardColor() throws {
        let plan = try plan(["pattern": "stars"], nil)
        XCTAssertNil(plan.themeColors)
        XCTAssertEqual(plan.items, ["card"])
        XCTAssertEqual(plan.fallback, "background")
        XCTAssertEqual(plan.patternName, "")
    }

    func testAWallpaperWithItsOwnColorsDoesNotAskTheTheme() throws {
        func plan(_ fields: LoomRecord) -> LoomWallpaperPlan? {
            LoomWallpaperPlan(fields, isDark: false) {
                XCTFail("the theme is asked")
                return (.color(red), 3)
            }
        }
        let own = try XCTUnwrap(plan(["type": "wallpaper", "colors": .list(["red", "blue"]), "rotation": 30, "pattern": "stars", "intensity": 80]))
        XCTAssertNil(own.themeColors)
        XCTAssertEqual(own.items, ["red", "blue"])
        XCTAssertEqual([own.fallback, own.patternName], ["clear", "stars"])
        XCTAssertEqual(own.phase, 0)
        XCTAssertEqual(own.rotation, 30)
        XCTAssertEqual(own.pattern, LoomWallpaperPatternArgs(tiled: true, blend: true, opacity: 0.8, fromBottom: true))
        let bare = try XCTUnwrap(plan(["type": "wallpaper", "colors": "red", "pattern": "stars"]))
        XCTAssertEqual(bare.items, [])
        XCTAssertEqual(bare.pattern, LoomWallpaperPatternArgs(tiled: false, blend: false, opacity: 1, fromBottom: false))
        XCTAssertNil(plan(["type": "wallpaper", "colors": "red"]))
        XCTAssertNil(plan(["type": "wallpaper", "colors": .list([])]))
        XCTAssertNil(plan(["type": "radial"]))
    }

    func testWallpapersAreEqualOnlyWhenEveryPartIsEqual() throws {
        let first = try image(), second = try image(), size = CGSize(width: 10, height: 20)
        func pattern(_ image: LoomPixelImage, _ size: CGSize, _ color: LoomColor, _ intensity: CGFloat, _ rotation: CGFloat) -> LoomWallpaperMode {
            .pattern(image, size: size, colors: [color], intensity: intensity, rotation: rotation)
        }
        let modes: [LoomWallpaperMode] = [.color(red), .color(blue), .gradient([red], rotation: 0), .gradient([blue], rotation: 0), .gradient([red], rotation: 90),
                                          pattern(first, size, red, 50, 0), pattern(second, size, red, 50, 0), pattern(first, .zero, red, 50, 0),
                                          pattern(first, size, blue, 50, 0), pattern(first, size, red, 60, 0), pattern(first, size, red, 50, 90)]
        for (row, one) in modes.enumerated() {
            for (column, other) in modes.enumerated() { XCTAssertEqual(one == other, row == column, "\(row) \(column)") }
        }
    }

    func testTheProviderGoesBeforeTheStoredWallpaper() {
        var theme = LoomTheme.light
        (theme.wallpaper, theme.wallpaperPhase) = (.color(red), 1)
        XCTAssertEqual(theme.currentWallpaper.mode, .color(red))
        XCTAssertEqual(theme.currentWallpaper.phase, 1)
        theme.wallpaperProvider = { [blue] in (.color(blue), 2) }
        XCTAssertEqual(theme.currentWallpaper.mode, .color(blue))
        XCTAssertEqual(theme.currentWallpaper.phase, 2)
        theme.wallpaperProvider = { (nil, 2) }
        XCTAssertNil(theme.currentWallpaper.mode)
    }
}
