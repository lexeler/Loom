import Foundation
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
            }
        }
    }

    private func colors(_ picture: LoomTilemapPicture, _ sheets: [LoomGamePixels?], part: Int = 0, row: Int = 0) throws -> [Color] {
        guard case let .chunks(chunks) = picture.parts[part] else { throw XCTSkip("no tiles") }
        let whole = LoomPixelRect(x: 0, y: 0, width: picture.chunkWidth, height: picture.chunkHeight)
        guard let drawn = picture.pixels(of: chunks[0], whole, width: whole.width, height: whole.height, atlases: sheets) else { return [] }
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

    func testTintAndTransparentColorChangeOnlyTheirOwnSheet() throws {
        var tinted = map([[1, 2, 3, 0, 0, 0, 0, 0], [0, 0, 0, 3, 0, 0, 0, 0]])
        tinted.layers[1].tint = 0x8080_80FF
        tinted.tilesets[0].transparentColor = 0x00FF_00FF
        let shown = picture(tinted)
        XCTAssertEqual(kinds(shown), ["chunks 1"])
        XCTAssertEqual(shown.atlases.count, 2)
        let base = try XCTUnwrap(sheet([red, green, blue])), sheets = shown.atlases.map { $0.adjusted(base) }
        XCTAssertEqual(Set(shown.atlases.map(\.key)).count, 2)
        XCTAssertEqual(try colors(shown, sheets), [red, red, none, none, blue, blue, [0, 0, 128, 255], [0, 0, 128, 255]])
        var half = try XCTUnwrap(shown.atlases.last)
        (half.clear, half.tint) = (nil, 0xFF00_FF80)
        XCTAssertEqual(Array(half.adjusted(try XCTUnwrap(sheet([[100, 100, 100, 200]]))).bytes.prefix(4)), [50, 0, 50, 100])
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
        func frames(_ visible: CGRect, _ width: Int, _ height: Int) -> [CGRect] {
            sky.pictures = [picture]
            sky.steps = [.picture(0)]
            guard case let .backdrop(backdrop)? = self.picture(sky, visible: visible).parts.first else { return [] }
            return backdrop.frames(width: width, height: height)
        }
        let view = CGRect(x: 0, y: 0, width: 20, height: 10)
        XCTAssertEqual(frames(view, 8, 8), [CGRect(x: 3, y: 1, width: 8, height: 8)])
        picture.repeatsX = true
        XCTAssertEqual(frames(view, 8, 8).map(\.minX), [-5, 3, 11, 19])
        picture.repeatsY = true
        XCTAssertEqual(frames(view, 8, 8).count, 12)
        XCTAssertEqual(frames(CGRect(x: 0, y: 0, width: 5_000, height: 5_000), 1, 1), [])
        XCTAssertEqual(frames(view, 0, 8), [])
        picture.visible = false
        XCTAssertEqual(frames(view, 8, 8), [])
    }

    func testBigTilesReachAcrossTheEdgeOfAPicture() throws {
        var tall = map([[UInt32](repeating: 0, count: 40 * 20)], width: 40, height: 20)
        tall.tilesets.append(LoomTileset(firstGid: 4, image: "tall", tileWidth: 6, tileHeight: 6, columns: 1, tileCount: 1))
        tall.layers[0].gids[16 * 40 + 15] = 4
        let shown = picture(tall, visible: CGRect(x: 0, y: 0, width: 80, height: 40)), sheets = [nil, sheet([red], side: 6)]
        XCTAssertEqual(shown.chunks.map(\.index), [0, 1, 2, 3, 4, 5])
        func isRed(_ chunk: Int, _ x: Int, _ y: Int) -> Bool {
            let whole = LoomPixelRect(x: 0, y: 0, width: 32, height: 32)
            guard let drawn = shown.pixels(of: shown.chunks[chunk], whole, width: 32, height: 32, atlases: sheets) else { return false }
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
