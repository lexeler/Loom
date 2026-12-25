import Foundation
import LoomCore
import LoomGame
@testable import Loom2D
import XCTest

final class MapPictureTests: XCTestCase {
    private typealias Color = [UInt8]
    private let red: Color = [255, 0, 0, 255], green: Color = [0, 255, 0, 255], blue: Color = [0, 0, 255, 255], none: Color = [0, 0, 0, 0]

    private func sheet(_ colors: [Color], side: Int = 2) -> LoomGamePixels? {
        LoomGamePixels(width: colors.count * side, height: side, bytes: (0..<side).flatMap { _ in colors.flatMap { color in (0..<side).flatMap { _ in color } } })
    }

    private func map(_ gids: [[UInt32]], width: Int = 4, height: Int = 2) -> LoomTilemap {
        LoomTilemap(width: width, height: height, tileWidth: 2, tileHeight: 2, tilesets: [LoomTileset(image: "a", tileWidth: 2, tileHeight: 2, columns: 3, tileCount: 3)],
                    layers: gids.enumerated().map { LoomTileLayer(name: "\($0)", width: width, height: height, gids: $1) })
    }

    private func picture(_ map: LoomTilemap, visible: CGRect = CGRect(x: 0, y: 0, width: 40, height: 40), isFollowed: Bool = false, draw: Set<String>? = nil, time: Double = 0) -> LoomTilemapPicture {
        var tiles = LoomGameRules2D.Tilemap(element: nil, mapValue: .null, map: map, origin: .zero, atlasKeys: map.tilesets.map { "image:" + $0.image }, drawing: nil)
        tiles.draw = draw
        tiles.changed()
        return LoomTilemapPicture(tiles, visible: visible, isFollowed: isFollowed, arts: [:], time: time)
    }

    private func kinds(_ picture: LoomTilemapPicture) -> [String] {
        picture.parts.map { part in
            switch part {
            case let .chunks(chunks): return "chunks \(chunks.count)"
            case let .tiles(tiles): return "tiles \(tiles.count)"
            case .backdrop: return "backdrop"
            case .color: return "color"
            }
        }
    }

    private func colors(_ picture: LoomTilemapPicture, _ sheets: [LoomGamePixels?], part: Int = 0, row: Int = 0) throws -> [Color] {
        guard case let .chunks(chunks) = picture.parts[part] else { throw XCTSkip("no tiles") }
        let whole = LoomPixelRect(x: 0, y: 0, width: picture.chunkWidth, height: picture.chunkHeight)
        guard let drawn = picture.pixels(of: chunks[0], whole, width: whole.width, height: whole.height, sheets: { sheets[$0] }) else { return [] }
        return (0..<8).map { x in Array(drawn.bytes[(row * whole.width + x) * 4..<(row * whole.width + x + 1) * 4]) }
    }

    func testAPlainMapStaysOnePicture() {
        let plain = map([[1, 2, 3, 0, 0, 0, 0, 0], [0, 0, 0, 1, 0, 0, 0, 0]])
        XCTAssertEqual(kinds(picture(plain)), ["chunks 1"])
        XCTAssertEqual(picture(plain).atlases.map(\.key), ["image:a"])
        XCTAssertNil(picture(plain).nextFrame)
        XCTAssertEqual(kinds(picture(plain, draw: ["1"])), ["chunks 1"])
        XCTAssertEqual(kinds(picture(plain, draw: [])), [])
    }

    func testOffsetAndParallaxMoveALayerWithTheCamera() throws {
        var moved = map([[1, 0, 0, 0, 0, 0, 0, 0], [2, 0, 0, 0, 0, 0, 0, 0], [3, 0, 0, 0, 0, 0, 0, 0]])
        moved.layers[1].offset = SIMD2(5, -3)
        moved.layers[1].parallax = SIMD2(0.5, 0)
        moved.parallaxOrigin = SIMD2(10, 0)
        func origins(_ picture: LoomTilemapPicture) -> [CGPoint] { picture.chunks.map(\.frame.origin) }
        XCTAssertEqual(origins(picture(moved)), [.zero, CGPoint(x: 5, y: -3), .zero])
        let view = CGRect(x: 0, y: 0, width: 30, height: 20)
        XCTAssertEqual(origins(picture(moved, visible: view, isFollowed: true)), [.zero, CGPoint(x: 5 + 2.5, y: -3 + 10), .zero])
        XCTAssertEqual(origins(picture(moved, visible: view.offsetBy(dx: 8, dy: 2), isFollowed: true)), [.zero, CGPoint(x: 5 + 6.5, y: -3 + 12), .zero])
        moved.layers[1].parallax = SIMD2(0, 0)
        XCTAssertEqual(picture(moved, visible: CGRect(x: 100_000, y: 0, width: 30, height: 20), isFollowed: true).chunks.map(\.part), [1])
    }

    func testTintAndTransparentColorChangeOnlyTheirOwnLayer() throws {
        var tinted = map([[1, 2, 3, 0, 0, 0, 0, 0], [0, 0, 0, 3, 0, 0, 0, 0]])
        tinted.layers[1].tint = 0x8080_80FF
        tinted.tilesets[0].transparentColor = 0x00FF_00FF
        let shown = picture(tinted)
        XCTAssertEqual(kinds(shown), ["chunks 1"])
        XCTAssertEqual(try colors(shown, [sheet([red, green, blue])]), [red, red, none, none, blue, blue, [0, 0, 128, 255], [0, 0, 128, 255]])
    }

    func testATileIsColoredWhileItIsDrawn() throws {
        func drawn(_ color: Color, _ ink: LoomTileInk, opacity: Float = 1) throws -> Color {
            let atlas = try XCTUnwrap(sheet([color])), whole = LoomPixelRect(x: 0, y: 0, width: 2, height: 2)
            var sheet = try XCTUnwrap(P2TileSheet(whole, width: 2, height: 2))
            sheet.draw(atlas, whole, x: 0, y: 0, flips: 0, opacity: opacity, ink: ink)
            let bytes = sheet.bytes, first = Array(bytes.prefix(4))
            XCTAssertEqual(bytes, (0..<4).flatMap { _ in first })
            if opacity == 1 { XCTAssertEqual(atlas.inked(ink).bytes, bytes) }
            return first
        }
        let brown: Color = [200, 100, 50, 255]
        func tint(_ tint: UInt32) -> LoomTileInk { LoomTileInk(clear: nil, tint: tint) }
        XCTAssertEqual(try drawn(brown, .plain), brown)
        XCTAssertEqual(try drawn(brown, tint(0x8040_C0FF)), [100, 25, 38, 255])
        XCTAssertEqual(try drawn(brown, tint(0xFFFF_FF80)), [100, 50, 25, 128])
        XCTAssertEqual(try drawn(brown, tint(0xFFFF_FF00)), none)
        XCTAssertEqual(try drawn([100, 100, 100, 200], tint(0xFF00_FF80)), [50, 0, 50, 100])
        XCTAssertEqual(try drawn(brown, tint(0x00FF_00FF), opacity: 0.5), [0, 50, 0, 128])
        XCTAssertEqual(try drawn(brown, LoomTileInk(clear: 0xC864_32FF, tint: 0x8040_C0FF)), none)
        XCTAssertEqual(try drawn([100, 50, 25, 128], LoomTileInk(clear: 0x6432_19FF, tint: LoomTilemap.untinted)), [100, 50, 25, 128])
    }

    func testColorsOfAMapNeverCopyAPicture() {
        var colored = map((0..<16).map { _ in [1, 2, 3, 0, 0, 0, 0, 0] })
        colored.tilesets = (0..<32).map { n in
            var set = LoomTileset(firstGid: UInt32(3 * n + 1), image: "a", tileWidth: 2, tileHeight: 2, columns: 3, tileCount: 3)
            set.transparentColor = UInt32(n) << 8 | 0xFF
            return set
        }
        for n in 0..<16 { colored.layers[n].tint = UInt32(n) << 8 | 0xFF }
        colored.pictures = (0..<32).map { n in
            var picture = LoomMapPicture(name: "\(n)", image: "a")
            (picture.tint, picture.transparentColor) = (UInt32(n) << 16 | 0xFF, UInt32(n) << 8 | 0xFF)
            return picture
        }
        colored.placed = (0..<500).map { n in
            var group = LoomPlacedTiles(name: "\(n)", tiles: [LoomPlacedTile(gid: 1, x: 0, y: 2, width: 2, height: 2)])
            group.tint = UInt32(n) << 8 | 0xFF
            return group
        }
        colored.steps = (0..<16).map(LoomMapStep.layer) + (0..<32).map(LoomMapStep.picture) + (0..<500).map(LoomMapStep.placed)
        let shown = picture(colored)
        XCTAssertEqual(shown.parts.count, 1 + 32 + 500)
        XCTAssertEqual(Set(shown.atlases.map(\.key)), ["image:a"])
        XCTAssertEqual(shown.atlases.count, 32 + 1)
    }

    func testAnimatedTilesAreCountedOverAllLayers() {
        var busy = map((0..<3).map { _ in [UInt32](repeating: 1, count: 100 * 100) }, width: 100, height: 100)
        busy.tilesets[0].tiles[0, default: LoomTileInfo()].frames = [LoomTileFrame(tile: 1, milliseconds: 100)]
        let shown = picture(busy, visible: CGRect(x: 0, y: 0, width: 200, height: 200))
        let tiles = shown.parts.reduce(0) { count, part in
            guard case let .tiles(tiles) = part else { return count }
            return count + tiles.count
        }
        XCTAssertEqual(tiles, LoomTilemapPicture.mostMovingTiles)
    }

    func testABudgetOfPicturesForgetsWhatIsNoLongerShown() {
        var budget = LoomPictureBudget<String>(most: 100)
        XCTAssertTrue(budget.admits("a", 40) && budget.admits("a", 40) && budget.admits("b", 30))
        XCTAssertFalse(budget.admits("c", 31))
        XCTAssertEqual(budget.bytes, 70)
        XCTAssertEqual(budget.finish(), [])
        XCTAssertTrue(budget.admits("b", 30))
        XCTAssertEqual(budget.finish(), ["a"])
        XCTAssertEqual(budget.bytes, 30)
        XCTAssertFalse(budget.admits("d", .max))
        XCTAssertTrue(budget.admits("c", 20))
        XCTAssertEqual(budget.finish(), [])
        XCTAssertTrue(budget.admits("d", 50))
        budget.forget("d")
        XCTAssertEqual(budget.bytes, 50)
        XCTAssertTrue(budget.admits("d", 50))
        budget.clear()
        XCTAssertTrue(budget.admits("e", 100))
    }

    func testAnimatedTilesAreDrawnApartAndNameTheNextFrame() throws {
        var animated = map([[1, 2, 2 | LoomTilemap.flipHorizontal, 3, 0, 0, 0, 0], [0, 0, 0, 0, 1, 0, 0, 0]])
        animated.tilesets[0].tiles[1, default: LoomTileInfo()].frames = [LoomTileFrame(tile: 1, milliseconds: 100), LoomTileFrame(tile: 2, milliseconds: 0), LoomTileFrame(tile: 0, milliseconds: 300)]
        let first = picture(animated, time: 0.03)
        XCTAssertEqual(kinds(first), ["chunks 1", "tiles 2", "chunks 1"])
        XCTAssertEqual(try XCTUnwrap(first.nextFrame), 0.07, accuracy: 1e-9)
        XCTAssertEqual(try colors(first, [sheet([red, green, blue])]), [red, red, none, none, none, none, blue, blue])
        for (time, x, wait) in [(0.0, 2, 0.1), (0.1, 0, 0.3), (0.399, 0, 0.001), (0.4, 2, 0.1), (40.05, 2, 0.05)] {
            let shown = picture(animated, time: time)
            guard case let .tiles(tiles) = shown.parts[1] else { return XCTFail("no tiles") }
            XCTAssertEqual(tiles.map(\.part.x), [x, x], "\(time)")
            XCTAssertEqual(tiles.map(\.flips), [0, LoomTilemap.flipHorizontal])
            XCTAssertEqual(tiles.map(\.frame), [CGRect(x: 2, y: 0, width: 2, height: 2), CGRect(x: 4, y: 0, width: 2, height: 2)])
            XCTAssertEqual(try XCTUnwrap(shown.nextFrame), wait, accuracy: 1e-6, "\(time)")
        }
        XCTAssertNil(picture(animated, visible: CGRect(x: 100, y: 0, width: 10, height: 10)).nextFrame)
    }

    func testANewPartRedrawsAllPictures() {
        var wide = map([[UInt32](repeating: 1, count: 40), [UInt32](repeating: 0, count: 40)], width: 40, height: 1)
        wide.tilesets[0].tiles[1, default: LoomTileInfo()].frames = [LoomTileFrame(tile: 1, milliseconds: 100)]
        var tiles = LoomGameRules2D.Tilemap(element: nil, mapValue: .null, map: wide, origin: .zero, atlasKeys: ["image:a"], drawing: nil)
        tiles.changed()
        let first = tiles.changes[0]
        tiles.map.layers[0].gids[0] = 3
        tiles.changed(chunk: 0)
        XCTAssertEqual(tiles.changes.map { $0 == first }, [false, true, true])
        let second = tiles.changes[0]
        tiles.map.layers[0].gids[0] = 2
        tiles.changed(chunk: 0)
        XCTAssertFalse(tiles.changes.contains { $0 == first || $0 == second })
    }

    func testAPlacedTileTurnsAroundItsPoint() throws {
        var placed = map([[0, 0, 0, 0, 0, 0, 0, 0]])
        var tile = LoomPlacedTile(gid: 2, x: 10, y: 20, width: 4, height: 6)
        tile.rotation = 90
        placed.placed = [LoomPlacedTiles(name: "things", tiles: [tile])]
        placed.steps = [.placed(0), .layer(0)]
        let shown = picture(placed)
        XCTAssertEqual(kinds(shown), ["tiles 1", "chunks 1"])
        guard case let .tiles(tiles) = shown.parts[0] else { return XCTFail("no tiles") }
        XCTAssertEqual(tiles[0].frame, CGRect(x: 10, y: 14, width: 4, height: 6))
        XCTAssertEqual([tiles[0].pivot], [CGPoint(x: 10, y: 20)])
        XCTAssertTrue(tiles[0].pixelSize(scale: 2, limit: 100) == (8, 12) && tiles[0].pixelSize(scale: 50, limit: 30) == (20, 30) && tiles[0].pixelSize(scale: .infinity, limit: 30) == (1, 1))
        let turnedFrame = tiles[0].turnedFrame(width: 20, height: 30)
        for (side, value) in zip([turnedFrame.minX, turnedFrame.minY, turnedFrame.width, turnedFrame.height], [10, 20, 6, 4] as [CGFloat]) { XCTAssertEqual(side, value, accuracy: 0.001) }
        XCTAssertEqual(kinds(picture(placed, visible: CGRect(x: 200, y: 0, width: 10, height: 10))).first, "tiles 0")
        let four = try XCTUnwrap(LoomGamePixels(width: 2, height: 2, bytes: red + green + blue + none)), whole = LoomPixelRect(x: 0, y: 0, width: 2, height: 2)
        func turned(_ degrees: Double, _ flips: UInt32 = 0) -> [Color]? {
            four.turned(whole, width: 2, height: 2, flips: flips, degrees: degrees).map { made in (0..<4).map { Array(made.bytes[$0 * 4..<$0 * 4 + 4]) } }
        }
        XCTAssertEqual(turned(0), [red, green, blue, none])
        XCTAssertEqual(turned(90), [blue, red, none, green])
        XCTAssertEqual(turned(180), [none, blue, green, red])
        XCTAssertEqual(turned(0, LoomTilemap.flipHorizontal), [green, red, none, blue])
        XCTAssertEqual(turned(0, LoomTilemap.flipDiagonal), [red, blue, green, none])
        XCTAssertNil(four.turned(whole, width: 2, height: 2, flips: 0, degrees: .nan))
        XCTAssertTrue(LoomGamePixels.box(width: 30, height: 40, degrees: 45) == (50, 50))
    }

    func testABackdropCoversTheViewWithBoundedCopies() {
        var sky = map([[0, 0, 0, 0, 0, 0, 0, 0]])
        var picture = LoomMapPicture(name: "sky", image: "sky", offset: SIMD2(3, 1))
        func tiling(_ visible: CGRect, _ width: Int, _ height: Int) -> (columns: Int, rows: Int, frames: [CGRect])? {
            sky.pictures = [picture]
            sky.steps = [.picture(0)]
            guard case let .backdrop(backdrop)? = self.picture(sky, visible: visible).parts.first else { return nil }
            return backdrop.tiling(width: width, height: height)
        }
        let view = CGRect(x: 0, y: 0, width: 20, height: 10)
        XCTAssertEqual(tiling(view, 8, 8)?.frames, [CGRect(x: 3, y: 1, width: 8, height: 8)])
        picture.repeatsX = true
        XCTAssertEqual(tiling(view, 8, 8)?.frames.map(\.minX), [-5, 3, 11, 19])
        picture.repeatsY = true
        XCTAssertEqual(tiling(view, 8, 8)?.frames.count, 12)
        XCTAssertEqual(tiling(view, 0, 8)?.frames, [])
        for (size, side) in [(CGSize(width: 1920, height: 1080), 32), (CGSize(width: 5_000, height: 5_000), 1), (CGSize(width: 40_000, height: 20), 8)] {
            guard let many = tiling(CGRect(origin: CGPoint(x: -100, y: 40), size: size), side, side) else { XCTFail("\(size)"); continue }
            XCTAssertTrue(many.columns * many.rows > 1 && many.frames.count <= 1024 && many.frames.count > 100, "\(size)")
            let box = many.frames.reduce(CGRect.null) { $0.union($1) }
            XCTAssertTrue(box.contains(CGRect(origin: CGPoint(x: -100, y: 40), size: size)), "\(size)")
            XCTAssertEqual(many.frames[0].size, CGSize(width: side * many.columns, height: side * many.rows))
            XCTAssertEqual((many.frames[0].minX - 3).truncatingRemainder(dividingBy: CGFloat(side)), 0)
        }
        XCTAssertNil(tiling(CGRect(x: 0, y: 0, width: 1e7, height: 1e7), 1, 1))
        picture.visible = false
        XCTAssertNil(tiling(view, 8, 8))
        XCTAssertEqual(sheet([red, blue], side: 1)?.repeated(columns: 2, rows: 2).bytes, (0..<4).flatMap { _ in red + blue })
    }

    func testTheClockOfAMapSleepsAsLongAsItsTiles() {
        var clock = LoomSceneryClock()
        XCTAssertEqual(clock.advance(to: 5, by: 1), 0)
        clock.waits(1)
        XCTAssertEqual(clock.advance(to: 6, by: 1), 1)
        clock.waits(4)
        XCTAssertEqual(clock.advance(to: 10.1, by: 0.5), 3.05, accuracy: 1e-9)
        clock.waits(nil)
        XCTAssertEqual(clock.advance(to: 60, by: 1), 3.3, accuracy: 1e-9)
    }

    func testTheBackgroundLiesUnderAllLayers() {
        var colored = map([[1, 0, 0, 0, 0, 0, 0, 0]])
        colored.background = 0x1020_30FF
        guard case let .color(color, frame)? = picture(colored).parts.first else { return XCTFail("no color") }
        XCTAssertEqual(color, 0x1020_30FF)
        XCTAssertEqual(frame, CGRect(x: 0, y: 0, width: 8, height: 4))
        XCTAssertEqual(picture(colored).parts.count, 2)
        XCTAssertEqual(kinds(picture(colored, draw: ["0"])), ["chunks 1"])
    }

    func testACompiledMapKeepsItsBackgroundAndTheOpacityOfItsObjects() {
        var kept = map([[1, 0, 0, 0, 0, 0, 0, 0]])
        kept.background = 0x1020_3080
        var tile = LoomPlacedTile(gid: 2, x: 10, y: 20, width: 4, height: 6)
        tile.opacity = 0.25
        kept.placed = [LoomPlacedTiles(name: "things", tiles: [tile, LoomPlacedTile(gid: 1, x: 0, y: 0, width: 2, height: 2)])]
        kept.placed[0].opacity = 0.5
        kept.objects = [LoomMapObject(width: 4, height: 2)]
        kept.objects[0].shape = .capsule
        kept.steps = [.layer(0), .placed(0)]
        XCTAssertEqual(LoomGameValues.tilemap(LoomGameValues.tilemap(kept))?.map, kept)
        guard case let .tiles(tiles)? = picture(kept).parts.last else { return XCTFail("no tiles") }
        XCTAssertEqual(tiles.map(\.opacity), [0.125, 0.5])
    }

    func testOnlyThePicturesInViewAreRead() {
        var far = map([[UInt32](repeating: 0, count: 64)], width: 64, height: 1)
        far.tilesets = (0..<4).map { LoomTileset(firstGid: UInt32($0 + 1), image: "\($0)", tileWidth: 2, tileHeight: 2, columns: 1, tileCount: 1) }
        far.layers[0].gids[0] = 1
        far.layers[0].gids[20] = 2
        far.layers[0].gids[50] = 4
        let shown = picture(far, visible: CGRect(x: 0, y: 0, width: 20, height: 2)), red = sheet([red])
        var read: [Int] = []
        for chunk in shown.chunks { _ = shown.pixels(of: chunk, LoomPixelRect(x: 0, y: 0, width: 32, height: 32), width: 32, height: 32) { index in read.append(index); return red } }
        XCTAssertEqual(read, [0])
    }

    func testAPieceOfAMapIsAsLargeAsTheScreenNeeds() {
        var large = map([[1, 0, 0, 0, 0, 0, 0, 0]])
        (large.tileWidth, large.tileHeight) = (1024, 64)
        let shown = picture(large, visible: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertTrue(shown.chunkSize(at: 1) == (4096, 1024))
        XCTAssertTrue(shown.chunkSize(at: 0.05) == (1024, 64))
        XCTAssertTrue(shown.chunkSize(at: .nan) == (4096, 1024))
        XCTAssertTrue(picture(map([[1, 0, 0, 0, 0, 0, 0, 0]])).chunkSize(at: 2) == (32, 32))
    }

    func testBigTilesReachAcrossTheEdgeOfAPicture() throws {
        var tall = map([[UInt32](repeating: 0, count: 40 * 20)], width: 40, height: 20)
        tall.tilesets.append(LoomTileset(firstGid: 4, image: "tall", tileWidth: 6, tileHeight: 6, columns: 1, tileCount: 1))
        tall.layers[0].gids[16 * 40 + 15] = 4
        let shown = picture(tall, visible: CGRect(x: 0, y: 0, width: 80, height: 40)), sheets = [nil, sheet([red], side: 6)]
        XCTAssertEqual(shown.chunks.map(\.index), [0, 1, 2, 3, 4, 5])
        func isRed(_ chunk: Int, _ x: Int, _ y: Int) -> Bool {
            let whole = LoomPixelRect(x: 0, y: 0, width: 32, height: 32)
            guard let drawn = shown.pixels(of: shown.chunks[chunk], whole, width: 32, height: 32, sheets: { sheets[$0] }) else { return false }
            return Array(drawn.bytes[(y * 32 + x) * 4..<(y * 32 + x + 1) * 4]) == red
        }
        XCTAssertTrue(isRed(0, 30, 28) && isRed(1, 0, 28) && isRed(3, 30, 1) && isRed(4, 3, 1))
        XCTAssertFalse(isRed(0, 29, 28) || isRed(1, 4, 28) || isRed(4, 3, 2) || isRed(0, 30, 27))
    }

    func testTheOrderOfDrawingDecidesWhichTileIsOnTop() throws {
        var wide = map([[1, 2, 0, 0, 0, 0, 0, 0]])
        wide.tilesets = [LoomTileset(image: "a", tileWidth: 4, tileHeight: 2, columns: 2, tileCount: 2)]
        let sheets = [LoomGamePixels(width: 8, height: 2, bytes: (0..<2).flatMap { _ in [red, red, red, red, blue, blue, blue, blue].flatMap { $0 } })]
        XCTAssertEqual(try colors(picture(wide), sheets), [red, red, blue, blue, blue, blue, none, none])
        wide.drawsLeftwards = true
        XCTAssertEqual(try colors(picture(wide), sheets), [red, red, red, red, blue, blue, none, none])
    }
}
