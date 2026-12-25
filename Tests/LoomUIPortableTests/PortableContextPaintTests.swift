#if LOOM_PORTABLE && !canImport(CoreGraphics)
import Foundation
import LoomCompiler
import LoomCore
import LoomGeometry
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableContextPaintTests: XCTestCase {
    private typealias Paint = LoomContextPaint

    private struct Shot {
        let width: Int
        let height: Int
        var bytes: [UInt8]

        func pixel(_ x: Int, _ y: Int) -> [UInt8] { Array(bytes[(y * width + x) * 4 ..< (y * width + x) * 4 + 4]) }
        func alpha(_ x: Int, _ y: Int) -> Int { Int(bytes[(y * width + x) * 4 + 3]) }
        var painted: Int { stride(from: 3, to: bytes.count, by: 4).reduce(0) { $0 + (bytes[$1] > 0 ? 1 : 0) } }
    }

    private final class Shaper: LoomTextShaper {
        func clusters(of text: String, style: LoomClusterStyle) -> [LoomGlyphCluster] {
            text.utf16.indices.enumerated().map { LoomGlyphCluster(range: NSRange(location: $0.offset, length: 1), advance: 10 + style.kern) }
        }
    }

    private final class Backend: LoomContextPictureBackend, LoomInkBackend {
        var texts = 0, regions: [CGRect] = [], ink: ((Int, Int) -> [UInt8])?

        func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }
        func draw(_ scene: LoomInkScene, in context: LoomDrawingContext, dirtyRect: CGRect) -> Bool { false }

        func image(of text: LoomHostTextLayout, in frame: CGRect, scale: CGFloat) -> LoomPixelImage? {
            texts += 1
            let width = Int((frame.width * scale).rounded()), height = Int((frame.height * scale).rounded())
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let area = CGRect(origin: .zero, size: text.size)
            for y in 0 ..< height {
                for x in 0 ..< width {
                    let point = CGPoint(x: frame.minX + (CGFloat(x) + 0.5) / scale, y: frame.minY + (CGFloat(y) + 0.5) / scale)
                    guard area.contains(point) else { continue }
                    let color = ink?(x, y) ?? [255, 255, 255, 255]
                    for channel in 0 ..< 4 { pixels[(y * width + x) * 4 + channel] = color[channel] }
                }
            }
            return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels)
        }

        func image(of scene: LoomInkScene, width: Int, height: Int, space: LoomColorSpace?, over previous: LoomPixelImage?) -> LoomPixelImage? { nil }

        func image(of ink: LoomInkScene, region: CGRect, scale: CGFloat) -> LoomPixelImage? {
            regions.append(region)
            let width = Int((region.width * scale).rounded()), height = Int((region.height * scale).rounded())
            return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](repeating: 255, count: width * height * 4))
        }
    }

    private static let side = CGSize(width: 40, height: 40)
    private let red = LoomContextCanvas.Color.coreGraphics(LoomColor(red: 1, green: 0, blue: 0))
    private let blue = LoomContextCanvas.Color.coreGraphics(LoomColor(red: 0, green: 0, blue: 1))
    private let isRed: [UInt8] = [0, 0, 255, 255]
    private let isBlue: [UInt8] = [255, 0, 0, 255]
    private let clear: [UInt8] = [0, 0, 0, 0]
    private let whole = CGRect(x: 0, y: 0, width: 40, height: 40)

    private func shot(_ tiles: LoomContextPaintTiles, size: CGSize = side, scale: CGFloat = 1) -> Shot {
        let width = Int(size.width * scale), height = Int(size.height * scale)
        var shot = Shot(width: width, height: height, bytes: [UInt8](repeating: 0, count: width * height * 4))
        for layer in tiles.layers(size: size, scale: scale, visible: CGRect(origin: .zero, size: size)) {
            guard let image = layer.contents as? LoomPixelImage else { continue }
            let left = Int((layer.frame.minX * scale).rounded()), top = Int((layer.frame.minY * scale).rounded())
            for y in 0 ..< image.height where top + y < height {
                for x in 0 ..< image.width where left + x < width {
                    for channel in 0 ..< 4 { shot.bytes[((top + y) * width + left + x) * 4 + channel] = image.pixels[y * image.bytesPerRow + x * 4 + channel] }
                }
            }
        }
        return shot
    }

    private func shot(_ paint: Paint, scale: CGFloat = 1) -> Shot {
        let tiles = LoomContextPaintTiles()
        tiles.plan = paint
        return shot(tiles, scale: scale)
    }

    private func line(_ from: CGPoint, _ to: CGPoint) -> CGPath {
        var path = CGPath()
        path.elements = [.move(from), .line(to)]
        return path
    }

    func testRectangleCoversExactPixelsAtBothScales() {
        let paint = Paint.fill(.rect(CGRect(x: 2, y: 3, width: 10, height: 5)), red)
        let one = shot(paint), two = shot(paint, scale: 2)
        XCTAssertEqual(one.painted, 50)
        XCTAssertEqual(one.pixel(2, 3), isRed)
        XCTAssertEqual(one.pixel(11, 7), isRed)
        XCTAssertEqual(one.pixel(12, 7), clear)
        XCTAssertEqual(two.painted, 200)
        XCTAssertEqual(two.pixel(4, 6), isRed)
        XCTAssertEqual(two.pixel(3, 6), clear)
    }

    func testFractionalEdgesAreSoft() {
        let picture = shot(.fill(.rect(CGRect(x: 2.5, y: 2, width: 4, height: 4)), red))
        XCTAssertEqual(Double(picture.alpha(2, 3)), 128, accuracy: 1)
        XCTAssertEqual(picture.alpha(3, 3), 255)
        XCTAssertEqual(Double(picture.alpha(6, 3)), 128, accuracy: 1)
    }

    func testEllipsesPathsAndRoundedRectangles() {
        let circle = shot(.fill(.ellipse(CGRect(x: 0, y: 0, width: 20, height: 20)), red))
        XCTAssertEqual(circle.pixel(10, 10), isRed)
        XCTAssertEqual(circle.pixel(0, 0), clear)
        XCTAssertTrue((300 ... 360).contains(circle.painted), "\(circle.painted)")
        let triangle = shot(.fill(.path(CGPath(polygon: [CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 0), CGPoint(x: 0, y: 30)])), red))
        XCTAssertEqual(triangle.pixel(5, 5), isRed)
        XCTAssertEqual(triangle.pixel(25, 25), clear)
        let rounded = shot(.fill(.path(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 30, height: 30), cornerWidth: 10, cornerHeight: 10, transform: nil)), red))
        XCTAssertEqual(rounded.pixel(0, 0), clear)
        XCTAssertEqual(rounded.pixel(0, 15), isRed)
        XCTAssertEqual(rounded.pixel(15, 0), isRed)
    }

    func testOverlapOfOneDirectionStaysFilled() {
        var path = CGPath()
        path.add(rect: CGRect(x: 0, y: 0, width: 20, height: 20))
        path.add(rect: CGRect(x: 10, y: 10, width: 20, height: 20))
        XCTAssertEqual(shot(.fill(.path(path), red)).pixel(15, 15), isRed)
    }

    func testStrokeCaps() {
        let path = line(CGPoint(x: 5, y: 20), CGPoint(x: 35, y: 20))
        func stroked(_ cap: LoomStrokeCap) -> Shot { shot(.stroke(.path(path), red, .init(width: 4, cap: cap))) }
        let butt = stroked(.butt), square = stroked(.square), round = stroked(.round)
        XCTAssertEqual(butt.painted, 120)
        XCTAssertEqual(butt.pixel(5, 18), isRed)
        XCTAssertEqual(butt.pixel(4, 20), clear)
        XCTAssertEqual(square.painted, 136)
        XCTAssertEqual(square.pixel(3, 18), isRed)
        XCTAssertEqual(round.pixel(4, 20), isRed)
        XCTAssertGreaterThan(round.alpha(3, 20), 128)
        XCTAssertTrue(round.alpha(3, 18) < 255)
    }

    func testStrokeJoins() {
        let rect = CGRect(x: 10, y: 10, width: 20, height: 20)
        let miter = shot(.stroke(.rect(rect), red, .init(width: 6, join: .miter)))
        let round = shot(.stroke(.rect(rect), red, .init(width: 6, join: .round)))
        XCTAssertEqual(miter.pixel(7, 7), isRed)
        XCTAssertEqual(round.pixel(7, 7), clear)
        XCTAssertEqual(round.pixel(20, 7), isRed)
        XCTAssertEqual(miter.pixel(20, 20), clear)
    }

    func testDashesLeaveGaps() {
        let path = line(CGPoint(x: 0, y: 20), CGPoint(x: 40, y: 20))
        let picture = shot(.stroke(.path(path), red, .init(width: 2, dash: [4])))
        XCTAssertEqual(picture.pixel(1, 19), isRed)
        XCTAssertEqual(picture.pixel(5, 19), clear)
        XCTAssertEqual(picture.pixel(9, 19), isRed)
        XCTAssertEqual(picture.painted, 40)
    }

    func testClippingGroupsAndTransforms() {
        let small = CGRect(x: 0, y: 0, width: 5, height: 5)
        let picture = shot(.group([
            .clipped(.rect(CGRect(x: 0, y: 0, width: 10, height: 10)), [.fill(.rect(whole), red)]),
            .transformed(LoomTransform(translationX: 20, y: 20), [.fill(.rect(small), blue)]),
            .isolated([.fill(.rect(CGRect(x: 30, y: 0, width: 5, height: 5)), blue)]),
            .culled(CGRect(x: 100, y: 100, width: 1, height: 1), [.fill(.rect(CGRect(x: 0, y: 30, width: 5, height: 5)), blue)]),
        ]))
        XCTAssertEqual(picture.painted, 150)
        XCTAssertEqual(picture.pixel(9, 9), isRed)
        XCTAssertEqual(picture.pixel(20, 20), isBlue)
        XCTAssertEqual(picture.pixel(34, 4), isBlue)
        XCTAssertEqual(picture.pixel(0, 30), clear)
        let scaled = shot(.transformed(LoomTransform(scaleX: 2, y: 2), [.fill(.rect(CGRect(x: 1, y: 1, width: 3, height: 3)), red)]))
        XCTAssertEqual(scaled.painted, 36)
        XCTAssertEqual(scaled.pixel(2, 2), isRed)
    }

    func testRoundClipsNest() {
        let picture = shot(.clipped(.ellipse(CGRect(x: 0, y: 0, width: 20, height: 20)), [
            .clipped(.rect(CGRect(x: 0, y: 0, width: 10, height: 20)), [.fill(.rect(whole), red)]),
            .fill(.rect(CGRect(x: 0, y: 30, width: 40, height: 10)), blue),
        ]))
        XCTAssertEqual(picture.pixel(2, 10), isRed)
        XCTAssertEqual(picture.pixel(0, 0), clear)
        XCTAssertEqual(picture.pixel(12, 10), clear)
        XCTAssertEqual(picture.pixel(5, 35), clear)
    }

    func testImageMaskTintsAndStaysUpright() throws {
        let top: [UInt8] = [255, 255, 255, 255, 255, 255, 255, 255]
        let mask = try XCTUnwrap(LoomPixelImage(width: 2, height: 2, bytesPerRow: 8, pixels: top + [UInt8](repeating: 0, count: 8)))
        let picture = shot(.imageMask(mask, CGRect(x: 10, y: 10, width: 20, height: 20), blue))
        XCTAssertEqual(picture.pixel(15, 11), isBlue)
        XCTAssertEqual(picture.pixel(15, 28), clear)
        XCTAssertEqual(picture.pixel(15, 8), clear)
        XCTAssertEqual(picture.pixel(8, 11), clear)
    }

    func testOnlyTheInvalidatedPartIsPaintedAgain() {
        for scale in [CGFloat(1), 2] {
            let tiles = LoomContextPaintTiles()
            tiles.plan = .fill(.rect(whole), red)
            _ = shot(tiles, scale: scale)
            let first = Int(1600 * scale * scale)
            XCTAssertEqual(tiles.paintedPixels, first)
            tiles.plan = .fill(.rect(whole), blue)
            tiles.invalidate(CGRect(x: 4, y: 4, width: 6, height: 6))
            let after = shot(tiles, scale: scale)
            XCTAssertEqual(tiles.paintedPixels, first + Int(36 * scale * scale))
            XCTAssertEqual(after.pixel(Int(5 * scale), Int(5 * scale)), isBlue)
            XCTAssertEqual(after.pixel(Int(12 * scale), Int(5 * scale)), isRed)
            _ = shot(tiles, scale: scale)
            XCTAssertEqual(tiles.paintedPixels, first + Int(36 * scale * scale))
        }
    }

    func testEmptyAndHugeRects() {
        let tiles = LoomContextPaintTiles()
        tiles.plan = .fill(.rect(whole), red)
        _ = shot(tiles)
        for empty in [CGRect.zero, .null, CGRect(x: 500, y: 500, width: 10, height: 10)] { tiles.invalidate(empty) }
        XCTAssertFalse(tiles.isStale)
        for (round, huge) in [CGRect(x: -1e9, y: -1e9, width: 3e9, height: 3e9), CGRect.infinite].enumerated() {
            tiles.invalidate(huge)
            XCTAssertEqual(shot(tiles).painted, 1600)
            XCTAssertEqual(tiles.paintedPixels, 1600 * (round + 2))
        }
        let far = CGRect(x: -1e12, y: -1e12, width: 3e12, height: 3e12)
        XCTAssertEqual(shot(.fill(.rect(far), red)).painted, 1600)
        XCTAssertEqual(shot(.fill(.ellipse(far), red)).painted, 1600)
        XCTAssertEqual(shot(.clipped(.rect(far), [.fill(.rect(whole), red)])).painted, 1600)
        for empty in [CGRect.zero, .null, CGRect(x: 5, y: 5, width: 0, height: 10)] {
            XCTAssertEqual(shot(.fill(.rect(empty), red)).painted, 0)
            XCTAssertEqual(shot(.clipped(.rect(empty), [.fill(.rect(whole), red)])).painted, 0)
        }
    }

    func testOnlyVisibleTilesArePaintedInATallView() {
        let size = CGSize(width: 600, height: 100_000), tiles = LoomContextPaintTiles()
        tiles.plan = .fill(.rect(CGRect(origin: .zero, size: size)), red)
        let top = tiles.layers(size: size, scale: 1, visible: CGRect(x: 0, y: 0, width: 600, height: 500))
        XCTAssertEqual(top.count, 4)
        XCTAssertEqual(tiles.paintedPixels, 600 * 512)
        let lower = tiles.layers(size: size, scale: 1, visible: CGRect(x: 0, y: 51_200, width: 600, height: 500))
        XCTAssertEqual(lower.first?.frame.minY, 51_200)
        XCTAssertEqual(tiles.paintedPixels, 600 * 1024)
    }

    func testTextIsPlacedAndClippedAndKept() {
        LoomTextShapers.current = Shaper()
        let backend = Backend()
        LoomPictureBackends.current = backend
        defer {
            LoomTextShapers.reset()
            LoomPictureBackends.current = nil
        }
        let label = LoomCoreTextBackend.Label("abc", font: LoomFont.systemFont(ofSize: 10), color: .black)
        let tiles = LoomContextPaintTiles()
        tiles.plan = .text(LoomContextText(label, at: CGPoint(x: 2, y: 3)))
        let picture = shot(tiles)
        XCTAssertEqual(picture.pixel(2, 3), [255, 255, 255, 255])
        XCTAssertEqual(picture.pixel(31, 3), [255, 255, 255, 255])
        XCTAssertEqual(picture.pixel(1, 3), clear)
        XCTAssertEqual(picture.pixel(2, 2), clear)
        XCTAssertEqual(picture.pixel(32, 3), clear)
        tiles.invalidate()
        _ = shot(tiles)
        XCTAssertEqual(backend.texts, 1)
        let boxed = shot(.text(LoomContextText(label, in: CGRect(x: 2, y: 3, width: 15, height: 6))))
        XCTAssertGreaterThan(boxed.painted, 0)
        for y in 0 ..< 40 {
            for x in 0 ..< 40 where !(2 ..< 17).contains(x) || !(3 ..< 9).contains(y) { XCTAssertEqual(boxed.alpha(x, y), 0) }
        }
    }

    func testUprightTextKeepsEveryPixelOfItsPicture() {
        LoomTextShapers.current = Shaper()
        let backend = Backend()
        LoomPictureBackends.current = backend
        defer {
            LoomTextShapers.reset()
            LoomPictureBackends.current = nil
        }
        backend.ink = { x, y in [UInt8(x * 3 % 200), UInt8(y * 5 % 200), UInt8((x + y) % 200), 200] }
        let label = LoomCoreTextBackend.Label("abc", font: LoomFont.systemFont(ofSize: 10), color: .black)
        for scale in [CGFloat(1), 1.5, 2] {
            for place in [CGPoint(x: 2, y: 3), CGPoint(x: 5.3, y: 7.7), CGPoint(x: -12.4, y: -4.1), CGPoint(x: 22.6, y: 33.2)] {
                let text = Paint.text(LoomContextText(label, at: place)), picture = shot(text, scale: scale)
                let left = Int(((place.x - 2) * scale).rounded()), top = Int(((place.y - 2) * scale).rounded())
                XCTAssertGreaterThan(picture.painted, 0)
                for y in 0 ..< picture.height {
                    for x in 0 ..< picture.width where picture.alpha(x, y) > 0 { XCTAssertEqual(picture.pixel(x, y), backend.ink?(x - left, y - top)) }
                }
                let clipped = shot(.clipped(.ellipse(whole), [text]), scale: scale), middle = Int(20 * scale)
                XCTAssertEqual(clipped.pixel(middle, middle), picture.pixel(middle, middle))
                XCTAssertEqual(clipped.alpha(0, 0), 0)
            }
        }
        let turned = shot(.transformed(LoomTransform(rotationAngle: 0.4), [.text(LoomContextText(label, at: CGPoint(x: 6, y: 3)))]))
        XCTAssertGreaterThan(turned.painted, 100)
        XCTAssertEqual(turned.alpha(39, 0), 0)
    }

    func testPreparedInkIsAskedOnlyForTheDirtyPart() throws {
        let backend = Backend()
        LoomPictureBackends.current = backend
        defer { LoomPictureBackends.current = nil }
        let ink = LoomContextInk(document: try LoomCompiler.compile("Rect().frame(width: 12, height: 8)"))
        ink.prepare(state: [:], size: CGSize(width: 12, height: 8), theme: .light, images: [:], labels: [:])
        let tiles = LoomContextPaintTiles()
        tiles.plan = .transformed(LoomTransform(translationX: 3, y: 4), [.prepared(ink)])
        let picture = shot(tiles, scale: 2)
        XCTAssertEqual(picture.painted, Int(ink.size.width * ink.size.height) * 4)
        XCTAssertEqual(picture.alpha(6, 8), 255)
        XCTAssertEqual(backend.regions, [CGRect(x: 0, y: 0, width: 12, height: 8)])
        tiles.invalidate(CGRect(x: 5, y: 5, width: 2, height: 3))
        XCTAssertEqual(shot(tiles, scale: 2).painted, picture.painted)
        XCTAssertEqual(backend.regions.last, CGRect(x: 2, y: 1, width: 2, height: 3))
    }

    func testInkPreparationKeepsImageFallbackAndState() throws {
        let ink = LoomContextInk(document: try LoomCompiler.compile("state side = 4\nHStack { Rect().frame(width: side, height: 8).id(\"anchor\") }"))
        let first = try XCTUnwrap(LoomBitmap.image([0, 0, 0, 255], width: 1, height: 1, bytesPerRow: 4, space: LoomRasterSpace.sRGB))
        let second = try XCTUnwrap(LoomBitmap.image([0, 0, 0, 255, 0, 0, 0, 255], width: 2, height: 1, bytesPerRow: 8, space: LoomRasterSpace.sRGB))
        var theme = LoomTheme.light
        theme.images = { _ in first }
        ink.prepare(state: ["side": .double(6)], size: CGSize(width: 20, height: 20), theme: theme, images: ["override": second])
        XCTAssertEqual(ink.scene.theme.images?("override")?.width, 2)
        XCTAssertEqual(ink.scene.theme.images?("fallback")?.width, 1)
        XCTAssertEqual(ink.geometry(of: "anchor")?.frame.width, 6)
        ink.prepare(state: ["side": .double(9)], size: CGSize(width: 20, height: 20), theme: theme, images: [:])
        XCTAssertEqual(ink.scene.theme.images?("override")?.width, 1)
        XCTAssertEqual(ink.geometry(of: "anchor")?.frame.width, 9)
    }

    func testViewKeepsPaintOnlyWhenAsked() throws {
        let document = try LoomCompiler.compile("Rect().frame(width: 40, height: 40)")
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let plain = LoomView(document: document, context: context, frame: whole, trust: .app)
        let inked = LoomView(document: document, context: context, frame: whole, trust: .app, usesContextInk: true)
        plain.setContextualPaint(.fill(.rect(whole), red))
        inked.setContextualPaint(.fill(.rect(whole), red))
        XCTAssertTrue(plain.contextPaintLayers(visible: whole).isEmpty)
        XCTAssertEqual(inked.contextPaintLayers(visible: whole).count, 1)
        XCTAssertFalse(inked.needsDisplay)
        inked.setContextualPaint(.fill(.rect(whole), blue), invalidating: CGRect(x: 0, y: 0, width: 4, height: 4))
        XCTAssertTrue(inked.needsDisplay)
        inked.setContextualPaint(nil)
        XCTAssertTrue(inked.contextPaintLayers(visible: whole).isEmpty)
    }
}
#endif
