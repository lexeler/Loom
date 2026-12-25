import Foundation
import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

private let red = LoomColor(red: 1, green: 0, blue: 0, alpha: 1), green = LoomColor(red: 0, green: 1, blue: 0, alpha: 1), blue = LoomColor(red: 0, green: 0, blue: 1, alpha: 1)
private let yellow = LoomColor(red: 1, green: 1, blue: 0, alpha: 1), cyan = LoomColor(red: 0, green: 1, blue: 1, alpha: 1), magenta = LoomColor(red: 1, green: 0, blue: 1, alpha: 1)

private extension LoomPixelImage {
    func colors(_ row: Int) throws -> String {
        guard (0 ..< height).contains(row) else { return "" }
        let grid = try XCTUnwrap(bgraPixels(space: LoomRasterSpace.sRGB))
        return String((0 ..< width).map { x -> Character in
            let start = row * grid.bytesPerRow + x * 4, pixel = grid.pixels[start ..< start + 4].map { $0 > 127 }
            return pixel[3] ? Array("wcmbygrk")[(pixel[2] ? 0 : 1) + (pixel[1] ? 0 : 2) + (pixel[0] ? 0 : 4)] : "."
        })
    }
}

final class HostTextPlanTests: XCTestCase {
    private func bar(_ x: CGFloat, _ color: LoomColor = red) -> LoomHostTextPlan.Fill { (CGRect(x: x, y: 0, width: 6 - x, height: 1), color) }

    private func plan(lines: Int = 1, backgroundFills: [LoomHostTextPlan.Fill] = [], lineFills: [[LoomHostTextPlan.Fill]] = [], fills: [LoomHostTextPlan.Fill] = [],
                      spoilers: [CGRect]? = nil, maskBounds: CGRect? = nil, _ decoration: LoomHostTextDecoration? = nil) -> LoomHostTextPlan {
        LoomHostTextPlan(lines: lines, backgroundFills: backgroundFills, lineFills: lineFills, fills: fills, spoilers: spoilers, spoilerMaskBounds: maskBounds, decoration: decoration)
    }

    private func drawn(_ plan: LoomHostTextPlan, _ spoiler: TextBox.SpoilerMode = .hidden, selection: [CGRect] = []) throws -> String {
        let context = try XCTUnwrap(LoomRasterSpace.context(width: 7, height: 1))
        plan.draw(in: context, spoiler: spoiler, selection: { selection }) { _ in
            context.setFillColor(blue)
            context.fill(CGRect(x: 2, y: 0, width: 4, height: 1))
        }
        return try XCTUnwrap(context.makeImage()).colors(0)
    }

    private func order(_ plan: LoomHostTextPlan) -> [String] {
        var order: [String] = []
        plan.walk(fill: { order.append("mark \(Int($0.rect.minX))") }, letters: { order.append("lines \($0)") })
        return order
    }

    func testEachLayerOfATextLiesOverTheOneBefore() throws {
        var passes: [LoomHostTextDecoration.Pass] = []
        let decoration = LoomHostTextDecoration(bounds: .zero) { context, pass, letters in
            passes.append(pass)
            context.setFillColor(red)
            context.fill(self.bar(0).rect)
            letters()
            context.setFillColor(magenta)
            context.fill(self.bar(5).rect)
        }
        let plan = plan(backgroundFills: [bar(1, green)], lineFills: [[bar(3, yellow)]], fills: [bar(4, cyan)], decoration)
        XCTAssertEqual(try drawn(plan), "rgbycm.")
        XCTAssertEqual(try drawn(plan, .only), "rgbycm.")
        XCTAssertEqual(passes, [.full, .glyphsOnly])
    }

    func testTheMarksOfALineLieBetweenItsLettersAndTheNextLine() {
        XCTAssertEqual(order(plan(lines: 4, backgroundFills: [bar(1)], lineFills: [[], [bar(2), bar(3)], [bar(4)]], fills: [bar(5)])),
                       ["mark 1", "lines 0..<2", "mark 2", "mark 3", "lines 2..<3", "mark 4", "lines 3..<4", "mark 5"])
        XCTAssertEqual(order(plan(lines: 2, lineFills: [[], [bar(1)], [bar(2)]])), ["lines 0..<2", "mark 1"])
        XCTAssertEqual(order(plan(lines: 0, backgroundFills: [bar(1)], lineFills: [[bar(2)]], fills: [bar(3)])), ["mark 1", "mark 3"])
    }

    func testHiddenWordsLeaveAHoleAndTheirOwnPassShowsOnlyThem() throws {
        let hidden = [CGRect(x: 1, y: 0, width: 1, height: 1), CGRect(x: 3, y: 0, width: 1, height: 1)], text = plan(backgroundFills: [bar(0, green)], spoilers: hidden)
        XCTAssertEqual(try drawn(text), "g.b.bb.")
        XCTAssertEqual(try drawn(text, .only), ".g.b...")
        XCTAssertEqual(try drawn(text, .shown), "ggbbbb.")
        XCTAssertEqual(try drawn(plan(backgroundFills: [bar(0, green)], spoilers: hidden, maskBounds: CGRect(x: 0, y: 0, width: 5, height: 1))), "g.b.b..")
        let framed = LoomHostTextDecoration(bounds: .zero) { context, _, letters in
            letters()
            context.setFillColor(magenta)
            context.fill(self.bar(0).rect)
        }
        XCTAssertEqual(try drawn(plan(spoilers: hidden, framed)), "mmmmmm.")
    }

    func testLettersThatFollowTheSelectionAreShownOnlyThere() throws {
        let following = LoomHostTextDecoration(bounds: .zero, clipsGlyphsToSelection: true) { context, _, letters in
            context.setFillColor(red)
            context.fill(self.bar(0).rect)
            letters()
            context.setFillColor(magenta)
            context.fill(self.bar(5).rect)
        }
        XCTAssertEqual(try drawn(plan(following)), "rrrrrm.")
        XCTAssertEqual(try drawn(plan(following), selection: [CGRect(x: 3, y: 0, width: 1, height: 1)]), "rrrbrm.")
        let free = LoomHostTextDecoration(bounds: .zero) { _, _, letters in letters() }
        plan(free).draw(in: try XCTUnwrap(LoomRasterSpace.context(width: 7, height: 1)), spoiler: .hidden, selection: { XCTFail("asked for a selection"); return [] }) { _ in }
    }

    func testAHighlightLiesUnderTheLetters() throws {
        let label = LoomCoreTextBackend.Label("a", font: .systemFont(ofSize: 10), color: .black), rect = CGRect(x: 0, y: 0, width: 4, height: 1)
        let highlight = try XCTUnwrap(try XCTUnwrap(label.layout(width: 100)).withHighlight([rect], color: yellow).decoration)
        XCTAssertEqual(try drawn(plan(highlight)), "yybbbb.")
        XCTAssertEqual(try drawn(plan(highlight), .only), "..bbbb.")
        XCTAssertEqual(highlight.bounds, rect)
    }
}

#if LOOM_PORTABLE
final class HostTextTilesTests: XCTestCase {
    private final class Backend: LoomTextPictureBackend, LoomContextPictureBackend, LoomInkBackend {
        var texts: [LoomPlacedText] = [], regions: [CGRect] = [], fails = false

        private func picture(_ area: CGRect, _ scale: CGFloat, _ draw: (LoomDrawingContext) -> Void) -> LoomPixelImage? {
            guard !fails, let context = LoomRasterSpace.context(width: Int((area.width * scale).rounded()), height: Int((area.height * scale).rounded())) else { return nil }
            context.translateBy(x: -area.minX * scale, y: area.maxY * scale)
            context.scaleBy(x: scale, y: -scale)
            draw(context)
            return context.makeImage()
        }

        func image(of texts: [LoomPlacedText], width: Int, height: Int, scale: CGFloat) -> LoomPixelImage? {
            self.texts += texts
            return picture(CGRect(x: 0, y: 0, width: CGFloat(width) / scale, height: CGFloat(height) / scale), scale) { context in
                for text in texts {
                    context.setFillColor(text.color)
                    for origin in text.layout.origins { context.fill(CGRect(x: text.origin.x + origin.x, y: text.origin.y + origin.y - 8, width: 10, height: 10)) }
                }
            }
        }

        func image(of ink: LoomInkScene, region: CGRect, scale: CGFloat) -> LoomPixelImage? {
            regions.append(region)
            return picture(region, scale) { context in
                for (y, color) in [(0, red), (5, green)] {
                    context.setFillColor(color)
                    context.fill(CGRect(x: 0, y: y, width: 10, height: 5))
                }
            }
        }

        func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }
        func image(of text: LoomHostTextLayout, in frame: CGRect, scale: CGFloat) -> LoomPixelImage? { nil }
        func image(of scene: LoomInkScene, width: Int, height: Int, space: LoomColorSpace?, over previous: LoomPixelImage?) -> LoomPixelImage? { nil }
        func draw(_ scene: LoomInkScene, in context: LoomDrawingContext, dirtyRect: CGRect) -> Bool { false }
    }

    private final class Picture {
        let image: LoomPixelImage
        init(_ image: LoomPixelImage) { self.image = image }
    }

    private let backend = Backend(), before = LoomPictureBackends.current, page = CGRect(x: -100, y: -100, width: 1000, height: 1000)

    override func setUp() { LoomPictureBackends.current = backend }
    override func tearDown() { LoomPictureBackends.current = before }

    private func layout(lines: Int = 1, fills: [(rect: CGRect, color: LoomColor)] = [], lineFills: [[(rect: CGRect, color: LoomColor)]] = [], spoilers: [CGRect] = [], _ decoration: LoomHostTextDecoration? = nil) throws -> LoomHostTextLayout {
        let line = LoomCoreTextBackend.Label("a", font: .systemFont(ofSize: 4), color: .black).line
        return try XCTUnwrap(LoomHostTextLayout(lines: [LoomShapedLine](repeating: line, count: lines), origins: (0 ..< lines).map { CGPoint(x: 0, y: $0 * 20 + 8) },
                                                size: CGSize(width: 12, height: lines * 20), lineHeight: 20, string: String(repeating: "a", count: lines), paletteIdentity: 0, supported: true,
                                                fills: fills, spoilers: spoilers.map { (NSRange(location: 0, length: 1), $0) }, decoration: decoration, lineFills: lineFills))
    }

    private func plain(clipsGlyphsToSelection: Bool = false) -> LoomHostTextDecoration {
        LoomHostTextDecoration(bounds: .zero, clipsGlyphsToSelection: clipsGlyphsToSelection) { _, _, letters in letters() }
    }

    private func colors(_ tile: (picture: Picture, frame: CGRect)?, _ y: Int) throws -> String {
        let tile = try XCTUnwrap(tile)
        return try tile.picture.image.colors(y - Int(tile.frame.minY))
    }

    func testABoxLiesUnderTheLettersAndMayBeLargerThanTheText() throws {
        let text = try layout(LoomHostTextDecoration(bounds: CGRect(x: -4, y: -6, width: 20, height: 40)) { context, _, letters in
            context.setFillColor(red)
            context.fill(CGRect(x: -4, y: -6, width: 18, height: 20))
            letters()
            context.setFillColor(green)
            context.fill(CGRect(x: 5, y: 0, width: 2, height: 4))
        })
        let shown = try XCTUnwrap(LoomHostTextTiles(text) { Picture($0) }.tiles(in: page, scale: 1, color: blue) { [] })
        XCTAssertEqual(shown.map(\.frame), [CGRect(x: -4, y: -6, width: 20, height: 40)])
        XCTAssertEqual(try colors(shown.first, -6), String(repeating: "r", count: 18) + "..")
        XCTAssertEqual(try colors(shown.first, 2), "rrrrbbbbbggbbbrrrr..")
        for y in [6, 9] { XCTAssertEqual(try colors(shown.first, y), "rrrrbbbbbbbbbbrrrr..") }
        XCTAssertEqual(try colors(shown.first, 33), String(repeating: ".", count: 20))
        XCTAssertEqual(backend.texts.count, 1)
    }

    func testAMarkOutsideTheTextIsNotCut() throws {
        let mark = [(rect: CGRect(x: -7, y: 0, width: 4, height: 4), color: red)]
        for text in [try layout(fills: mark, plain()), try layout(lineFills: [mark], plain()), try layout(plain()).withFills([], backgroundFills: mark)] {
            let shown = LoomHostTextTiles(text) { Picture($0) }.tiles(in: page, scale: 1, color: blue) { [] }?.first
            XCTAssertEqual(shown?.frame, CGRect(x: -7, y: -3, width: 21, height: 26))
            XCTAssertEqual(try colors(shown, 2), "rrrr...bbbbbbbbbb....")
        }
        let endless = (rect: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 1), color: green)
        XCTAssertEqual(try layout(fills: mark + [endless]).drawnBounds, CGRect(x: -7, y: 0, width: 19, height: 20))
    }

    func testAPictureIsKeptUntilTheInkOrTheScaleChanges() throws {
        let tiles = LoomHostTextTiles(try layout(plain())) { Picture($0) }
        func shown(_ color: LoomColor, scale: CGFloat = 1) throws -> (picture: Picture, frame: CGRect) { try XCTUnwrap(tiles.tiles(in: page, scale: scale, color: color) { [] }?.first) }
        let first = try shown(blue)
        XCTAssertTrue(try shown(blue).picture === first.picture)
        XCTAssertEqual(backend.texts.count, 1)
        XCTAssertEqual(try colors(shown(red), 2), "..rrrrrrrrrr....")
        XCTAssertEqual(backend.texts.count, 2)
        let dense = try shown(red, scale: 1.25)
        XCTAssertEqual(dense.frame, CGRect(x: -2.4, y: -3.2, width: 16.8, height: 26.4))
        XCTAssertEqual([dense.picture.image.width, dense.picture.image.height], [21, 33])
        XCTAssertEqual(backend.texts.count, 3)
    }

    func testOnlyATextThatFollowsTheSelectionIsDrawnAgainForIt() throws {
        _ = LoomHostTextTiles(try layout(plain())) { Picture($0) }.tiles(in: page, scale: 1, color: blue) { XCTFail("asked for a selection"); return [] }
        let tiles = LoomHostTextTiles(try layout(plain(clipsGlyphsToSelection: true))) { Picture($0) }
        func shown(_ selection: [CGRect]) throws -> (picture: Picture, frame: CGRect) { try XCTUnwrap(tiles.tiles(in: page, scale: 1, color: blue) { selection }?.first) }
        XCTAssertEqual(try colors(shown([]), 2), "................")
        let part = [CGRect(x: 3, y: 0, width: 4, height: 20)], first = try shown(part)
        XCTAssertEqual(try colors(first, 2), ".....bbbb.......")
        XCTAssertTrue(try shown(part).picture === first.picture)
    }

    func testOnlyThePartsNearTheWindowAreDrawnAndKept() throws {
        let tiles = LoomHostTextTiles(try layout(lines: 500, plain())) { Picture($0) }
        func shown(_ y: CGFloat) throws -> [(picture: Picture, frame: CGRect)] { try XCTUnwrap(tiles.tiles(in: CGRect(x: 0, y: y, width: 20, height: 50), scale: 1, color: blue) { [] }) }
        weak var first = try shown(0).first?.picture
        XCTAssertNotNil(first)
        XCTAssertLessThan(try XCTUnwrap(backend.texts.first).layout.lines.count, 60)
        XCTAssertEqual(try shown(1000).map(\.frame), [CGRect(x: -2, y: -3, width: 16, height: 1024), CGRect(x: -2, y: 1021, width: 16, height: 1024)])
        XCTAssertEqual(try zip(shown(1000), [1020, 1021]).map { try colors($0, $1) }, ["..bbbbbbbbbb....", "..bbbbbbbbbb...."])
        XCTAssertEqual(backend.texts.count, 2)
        XCTAssertNotNil(first)
        XCTAssertEqual(try colors(shown(5000).first, 5002), "..bbbbbbbbbb....")
        XCTAssertNil(first)
        XCTAssertEqual(try shown(20_000).count, 0)
        XCTAssertEqual(backend.texts.count, 3)
        let wide = LoomHostTextTiles(try layout(LoomHostTextDecoration(bounds: CGRect(x: 0, y: 0, width: 4000, height: 10)) { _, _, letters in letters() })) { Picture($0) }
        func across(_ x: CGFloat) throws -> [(picture: Picture, frame: CGRect)] { try XCTUnwrap(wide.tiles(in: CGRect(x: x, y: 0, width: 30, height: 9), scale: 1, color: blue) { [] }) }
        weak var left = try across(0).first?.picture
        XCTAssertEqual(try across(1000).map(\.frame), [CGRect(x: -2, y: -3, width: 1024, height: 26), CGRect(x: 1022, y: -3, width: 1024, height: 26)])
        XCTAssertNotNil(left)
        XCTAssertEqual(try across(3500).map(\.frame), [CGRect(x: 3070, y: -3, width: 930, height: 26)])
        XCTAssertNil(left)
    }

    func testATextThatCannotBeDrawnIsNotTriedInEachFrame() throws {
        let text = try layout(plain()), tiles = LoomHostTextTiles(text) { Picture($0) }
        backend.fails = true
        for _ in 0 ..< 2 { XCTAssertNil(tiles.tiles(in: page, scale: 1, color: blue) { [] }) }
        XCTAssertEqual(backend.texts.count, 1)
        backend.fails = false
        XCTAssertNotNil(tiles.tiles(in: page, scale: 1, color: red) { [] })
        XCTAssertNil(LoomHostTextTiles<Picture>(text) { _ in nil }.tiles(in: page, scale: 1, color: blue) { [] })
        let endless = try layout(LoomHostTextDecoration(bounds: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 1)) { _, _, letters in letters() })
        XCTAssertNil(LoomHostTextTiles(endless) { Picture($0) }.tiles(in: page, scale: 1, color: blue) { [] })
    }

    func testOnlyADecorationOrAMarkInHiddenWordsNeedsAPicture() throws {
        let marks = [(rect: CGRect(x: 0, y: 0, width: 6, height: 4), color: red)], hidden = [CGRect(x: 3, y: 0, width: 5, height: 20)]
        for text in [try layout(), try layout(fills: marks), try layout(spoilers: hidden)] { XCTAssertFalse(text.needsTiles) }
        let marked = try layout(fills: marks, spoilers: hidden)
        for text in [marked, try layout(lineFills: [marks], spoilers: hidden), try layout(spoilers: hidden).withFills([], backgroundFills: marks)] { XCTAssertTrue(text.needsTiles) }
        XCTAssertTrue(try layout(plain()).needsTiles)
        XCTAssertEqual(try colors(LoomHostTextTiles(marked) { Picture($0) }.tiles(in: page, scale: 1, color: blue) { [] }?.first, 2), "..rrr.....bb....")
    }

    func testASceneInADecorationKeepsItsPlaceAndItsClip() throws {
        let ink = LoomContextInk(document: try LoomCompiler.compile("Rect().frame(width: 10, height: 10)"))
        ink.prepare(state: [:], size: CGSize(width: 10, height: 10), theme: .light)
        var isDrawn = false
        let text = try layout(LoomHostTextDecoration(bounds: .zero) { context, _, letters in
            letters()
            context.translateBy(x: 1, y: 6)
            context.clip(to: CGRect(x: 0, y: 0, width: 10, height: 8))
            isDrawn = ink.draw(in: context, dirtyRect: CGRect(x: 0, y: 0, width: 6, height: 10))
        })
        let shown = LoomHostTextTiles(text) { Picture($0) }.tiles(in: page, scale: 1, color: blue) { [] }?.first
        XCTAssertTrue(isDrawn)
        XCTAssertEqual(backend.regions, [CGRect(x: 0, y: 0, width: 6, height: 8)])
        XCTAssertEqual(try [5, 6, 10, 11, 13, 14].map { try colors(shown, $0) },
                       ["..bbbbbbbbbb....", "..brrrrrrbbb....", "...rrrrrr.......", "...gggggg.......", "...gggggg.......", "................"])
    }
}
#endif
