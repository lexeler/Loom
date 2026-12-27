import AppKit
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI

final class WallpaperPatternLayerTests: XCTestCase {
    private final class Source: LoomImageSource {
        var loads: [CGSize] = []

        func handles(_ name: String) -> Bool { true }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            loads.append(CGSize(width: size.width * scale, height: size.height * scale))
            update(CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage(), false)
            return nil
        }
    }

    func testAPatternIsLoadedAgainForASharperScreenOrABiggerSize() {
        let layer = LoomWallpaperLayer(), source = Source()
        func width(_ size: CGSize, _ scale: CGFloat) -> Int? { layer.sourcePattern("dots", source: source, size: size, scale: scale)?.width }
        XCTAssertEqual(width(CGSize(width: 100, height: 60), 1), 100)
        XCTAssertEqual(width(CGSize(width: 100, height: 60), 2), 200)
        XCTAssertEqual(width(CGSize(width: 300, height: 60), 2), 600)
        XCTAssertEqual(width(CGSize(width: 100, height: 60), 2), 600)
        XCTAssertEqual(source.loads, [CGSize(width: 100, height: 60), CGSize(width: 200, height: 120), CGSize(width: 600, height: 120)])
    }

    func testAWallpaperWithoutColorsShowsTheWallpaperOfTheTheme() throws {
        let colors = [0x7FA381, 0xFFF5C5, 0x336F55, 0xFBE37D].map { LoomTheme.rgb($0) }, size = CGSize(width: 120, height: 90), tile = CGSize(width: 40, height: 200)
        let dots = try XCTUnwrap(CGContext(data: nil, width: 4, height: 5, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let source = "Rect().gradient(type: \"wallpaper\").frame(width: 120, height: 90).id(\"paper\")"
        var theme = LoomTheme.light
        theme.colors["card"] = colors[2]
        let view = LoomView(document: try LoomCompiler.compile(source), theme: theme, frame: NSRect(origin: .zero, size: size))
        func paper(_ wallpaper: LoomWallpaperMode?, phase: Int = 0) throws -> LoomWallpaperLayer {
            (theme.wallpaper, theme.wallpaperPhase) = (wallpaper, phase)
            view.theme = theme
            view.updateNow()
            return try XCTUnwrap((view.element(id: "paper")?.renderObject as? LoomLayer)?.paintHost.sublayers?.compactMap { $0 as? LoomWallpaperLayer }.first)
        }
        XCTAssertEqual(try paper(nil).backgroundColor, colors[2])
        XCTAssertEqual(try paper(.color(colors[1])).backgroundColor, colors[1])
        let swirl = try paper(.gradient(colors, rotation: 0), phase: 3)
        XCTAssertEqual(swirl.colors, colors.map(LoomWallpaperGradient.rgb))
        XCTAssertEqual(swirl.phase, 3)
        XCTAssertEqual(try paper(.gradient(Array(colors.prefix(3)), rotation: 0)).colors, colors.prefix(3).map(LoomWallpaperGradient.rgb))
        let layer = try paper(.pattern(dots, size: tile, colors: Array(colors.prefix(2)), intensity: 60, rotation: 90)), part = try XCTUnwrap(layer.tiles.first)
        XCTAssertEqual(layer.linear?.key, LoomWallpaperBackground.linearKey(top: colors[0].components ?? [], bottom: colors[1].components ?? [], rotation: 90, bounds: size))
        XCTAssertEqual(layer.tiles.map(\.frame), LoomWallpaperBackground.tileFrames(bounds: size, image: tile, tiled: true, fromBottom: true))
        XCTAssertTrue(part.contents as AnyObject? === dots)
        XCTAssertEqual(part.compositingFilter as? String, "softLightBlendMode")
        XCTAssertEqual(part.opacity, 0.6)
        theme.isDark = true
        XCTAssertEqual(try paper(theme.wallpaper).tiles.map(\.opacity), [1, 1])
        theme.colors["card"] = nil
        XCTAssertEqual(try paper(nil).backgroundColor, theme.colors["background"])
    }

    func testADarkPatternWithoutPixelsStaysBlack() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        var drawing = LoomPictureDrawing(size: CGSize(width: 4, height: 4))
        drawing.drawBackground(.background(image: LoomImage(size: CGSize(width: 4, height: 4)), intensity: 50, colors: [CGColor.white], rotation: nil), isDark: true, bubbled: true)
        drawing.draw(in: context)
        let bytes = try XCTUnwrap(context.makeImage()?.dataProvider?.data as Data?)
        XCTAssertEqual(Array(bytes.prefix(4)), [0, 0, 0, 255])
    }
}
