import Foundation
import XCTest
@testable import LoomCore
@_spi(LoomDesktop) @testable import LoomUI

final class ShaderGlyphAtlasPlanTests: XCTestCase {
    private typealias Plan = LoomGlyphAtlasPlan<String, String>
    private typealias Outline = LoomGlyphOutline<String>

    func testFractionalInkAndNullInkShareTheRoundedCell() throws {
        let plan = try XCTUnwrap(Plan(glyphs: ["g", " "], scale: 2) { glyph in
            if glyph == "g" {
                return ("line-g", 3, 5, 2, CGRect(x: -1.25, y: -2.25, width: 5.5, height: 8.5))
            }
            return ("line-space", 7.25, 5.25, 1, .null)
        })

        XCTAssertEqual(plan.glyphs, ["g", " "])
        XCTAssertEqual(plan.lines, ["line-g", "line-space"])
        XCTAssertTrue(plan.outlines.isEmpty)
        XCTAssertEqual(plan.originPixels.x, 5)
        XCTAssertEqual(plan.originPixels.y, 15)
        XCTAssertEqual(plan.cellPixels.width, 22)
        XCTAssertEqual(plan.cellPixels.height, 22)
        XCTAssertEqual(plan.pixelWidth, 44)
        XCTAssertEqual(plan.pixelHeight, 22)

        let cells = plan.cells()
        let first = LoomAtlasCell(uv: [0, 0, 0.5, 1], size: (11, 11), offset: (3, -2))
        let second = LoomAtlasCell(uv: [0.5, 0, 0.5, 1], size: (11, 11), offset: (3, -2))
        XCTAssertEqual(cells.ordered, [first, second])
        XCTAssertEqual(cells.byGlyph, ["g": first, " ": second])
    }

    func testOutlinesSkipMissingGlyphsAndKeepTheirOwnBounds() throws {
        let plan = try XCTUnwrap(Plan(outlines: ["a", " ", "b"], scale: 2) { glyph, scale in
            XCTAssertEqual(scale, 2)
            switch glyph {
            case "a":
                return Outline(glyph: glyph, path: "path-a", bounds: CGRect(x: -1.25, y: -3.25, width: 2.25, height: 3.75), scale: scale)
            case "b":
                return Outline(glyph: glyph, path: "path-b", bounds: CGRect(x: 0, y: 0, width: 1, height: 1), scale: scale)
            default:
                return nil
            }
        })

        XCTAssertEqual(plan.glyphs, ["a", "b"])
        XCTAssertTrue(plan.lines.isEmpty)
        XCTAssertEqual(plan.outlines.map(\.path), ["path-a", "path-b"])
        XCTAssertEqual(plan.outlines.map(\.rect), [
            CGRect(x: -2.5, y: -4.5, width: 5, height: 6.5),
            CGRect(x: -1, y: -1, width: 3.5, height: 3.5),
        ])
        XCTAssertEqual(plan.originPixels.x, 1)
        XCTAssertEqual(plan.originPixels.y, 1)
        XCTAssertEqual(plan.cellPixels.width, 12)
        XCTAssertEqual(plan.cellPixels.height, 15)
        XCTAssertEqual(plan.pixelWidth, 24)
        XCTAssertEqual(plan.pixelHeight, 15)

        let cells = plan.cells()
        let first = LoomAtlasCell(uv: [Float(1) / 24, Float(1) / 15, Float(10) / 24, Float(13) / 15], size: (5, 6.5), offset: (0, -1.25))
        let second = LoomAtlasCell(uv: [Float(13) / 24, Float(1) / 15, Float(7) / 24, Float(7) / 15], size: (3.5, 3.5), offset: (0.75, 0.75))
        XCTAssertEqual(cells.ordered, [first, second])
        XCTAssertEqual(cells.byGlyph, ["a": first, "b": second])
    }

    func testGridWrapsAfterSixteenColumns() throws {
        let glyphs = (0..<17).map { String($0) }
        let plan = try XCTUnwrap(Plan(glyphs: glyphs, scale: 0.5) { ($0, 2, 1, 1, .null) })
        XCTAssertEqual(plan.scale, 1)
        XCTAssertEqual(plan.columns, 16)
        XCTAssertEqual(plan.rows, 2)
        XCTAssertEqual(plan.pixelWidth, 64)
        XCTAssertEqual(plan.pixelHeight, 8)
        let cells = plan.cells()
        XCTAssertEqual(cells.ordered.count, 17)
        XCTAssertEqual(cells.byGlyph["15"]?.uv, [Float(15) / 16, 0, Float(1) / 16, 0.5])
        XCTAssertEqual(cells.byGlyph["16"]?.uv, [0, 0.5, Float(1) / 16, 0.5])
        XCTAssertEqual(cells.ordered.last, cells.byGlyph["16"])
    }

    func testGridReducesColumnsToFitTextureWidth() throws {
        let plan = try XCTUnwrap(Plan(glyphs: ["a", "b", "c"], scale: 1) { ($0, 1022, 1, 1, .null) })
        XCTAssertEqual(plan.columns, 2)
        XCTAssertEqual(plan.rows, 2)
        XCTAssertEqual(plan.pixelWidth, 2048)
        XCTAssertEqual(plan.pixelHeight, 8)
    }

    func testTextureDimensionAndPixelCountLimits() throws {
        let plan = try XCTUnwrap(Plan(glyphs: ["a"], scale: 1) { ($0, 2046, 510, 0, .null) })
        XCTAssertEqual(plan.pixelWidth, 2048)
        XCTAssertEqual(plan.pixelHeight, 512)
        XCTAssertNil(Plan(glyphs: ["a"], scale: 1) { ($0, 2047, 0, 0, .null) })
        XCTAssertNil(Plan(glyphs: ["a"], scale: 1) { ($0, 0, 2047, 0, .null) })
        XCTAssertNil(Plan(glyphs: ["a"], scale: 1) { ($0, 2046, 511, 0, .null) })

        let clamped = try XCTUnwrap(Plan(glyphs: ["a"], scale: 5) { ($0, 0, 0, 0, .null) })
        XCTAssertEqual(clamped.scale, 4)
        XCTAssertEqual(clamped.pixelWidth, 8)
        XCTAssertEqual(clamped.pixelHeight, 8)
    }

    func testRejectsEmptyPlansAndInvalidMeasurements() {
        XCTAssertNil(Plan(glyphs: [], scale: 1) { ($0, 0, 0, 0, .null) })
        XCTAssertNil(Plan(outlines: [], scale: 1) { _, _ in nil })
        XCTAssertNil(Plan(outlines: [" "], scale: 1) { _, _ in nil })
        XCTAssertNil(Plan(glyphs: ["a"], scale: .nan) { ($0, 0, 0, 0, .null) })
        XCTAssertNil(Plan(outlines: ["a"], scale: .infinity) { _, _ in nil })
        XCTAssertNil(Plan(glyphs: ["a"], scale: 1) { ($0, .nan, 0, 0, .null) })
        XCTAssertNil(Plan(glyphs: ["a"], scale: 1) { ($0, 0, .infinity, 0, .null) })
        XCTAssertNil(Plan(glyphs: ["a"], scale: 1) { ($0, .greatestFiniteMagnitude, 0, 0, .null) })
        XCTAssertNil(Outline(glyph: "a", path: "path-a", bounds: .null, scale: 1))
        XCTAssertNil(Outline(glyph: "a", path: "path-a", bounds: .infinite, scale: 1))
        let far = CGRect(x: 1e40, y: 0, width: 10, height: 10)
        XCTAssertNil(Outline(glyph: "a", path: "path-a", bounds: far, scale: 1))
    }

    func testSpecDeduplicatesGraphemesAndReadsFontOptions() throws {
        let spec = try XCTUnwrap(LoomGlyphAtlasSpec([
            "glyphs": .string("b👩‍💻be\u{301}👩‍💻éa"),
            "size": .double(24.5),
            "weight": .string("semibold"),
            "font": .string("caption"),
            "design": .string("rounded"),
            "features": .list([.string("tnum"), .string("liga"), .string("tnum")]),
            "digits": .bool(true),
            "outline": .bool(true),
            "wrap": .string("clamp"),
            "filter": .string("nearest"),
        ]))
        XCTAssertEqual(spec.glyphs, ["b", "👩‍💻", "e\u{301}", "a"])
        XCTAssertEqual(spec.font.size, 24.5)
        XCTAssertEqual(spec.font.weight, "semibold")
        XCTAssertEqual(spec.font.style, "caption")
        XCTAssertEqual(spec.font.designName, "rounded")
        XCTAssertEqual(spec.font.features, "tnum,liga")
        XCTAssertEqual(spec.font.digits, true)
        XCTAssertTrue(spec.outline)
    }

    func testSpecEnforcesGlyphAndSizeLimits() throws {
        let glyphs = (0...256).compactMap { UnicodeScalar(0x4E00 + $0).map(Character.init) }
        let accepted = try XCTUnwrap(LoomGlyphAtlasSpec(["glyphs": .string(String(glyphs.prefix(256))), "size": .int(200)]))
        XCTAssertEqual(accepted.glyphs.count, 256)
        XCTAssertEqual(accepted.font.size, 200)
        XCTAssertFalse(accepted.outline)
        XCTAssertNil(LoomGlyphAtlasSpec(["glyphs": .string(String(glyphs))]))
        XCTAssertNil(LoomGlyphAtlasSpec(["glyphs": .string(String(repeating: "a", count: 4097))]))
        XCTAssertNil(LoomGlyphAtlasSpec(["glyphs": .string("")]))
        XCTAssertNil(LoomGlyphAtlasSpec(["glyphs": .string("a"), "size": .double(.nan)]))
        XCTAssertNil(LoomGlyphAtlasSpec(["glyphs": .string("a"), "size": .int(0)]))
        XCTAssertNil(LoomGlyphAtlasSpec(["glyphs": .string("a"), "size": .int(201)]))
        XCTAssertNil(LoomGlyphAtlasSpec(["glyphs": .string("a"), "grid": .list([.int(1), .int(1)])]))
    }
}
