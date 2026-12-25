import XCTest
@_spi(LoomDesktop) @testable import LoomUI

final class ShaderInstancePackingTests: XCTestCase {
    private let values: [Float] = [10, 20, 0, 0, 2, 180, 0.5, 1, 2, 3, 4]

    func testInstanceWithoutAnAtlasUsesTheWholeTexture() {
        var instance = LoomShaderInstance(values: values, cell: 3)
        instance.values[2] = 6
        instance.values[3] = 8
        XCTAssertEqual(LoomShaderInstance.pack([instance], shown: [], atlas: nil),
                       [10, 20, 6, 8, 2, .pi, 0.5, 3, 0, 0, 1, 1, 1, 2, 3, 4, 0, 0, 0, 0])
    }

    func testShownValuesReplaceTargetsAndOpacityIsClamped() {
        let instances = [LoomShaderInstance(values: values), LoomShaderInstance(values: values)]
        var shown = values
        shown[0] = 40
        shown[6] = 1.5
        let packed = LoomShaderInstance.pack(instances, shown: [shown], atlas: nil)
        let stride = LoomShaderInstance.floatsPerInstance
        XCTAssertEqual(packed.count, stride * 2)
        XCTAssertEqual(packed[0], 40)
        XCTAssertEqual(packed[6], 1)
        XCTAssertEqual(packed[stride], 10)
        XCTAssertEqual(packed[stride + 6], 0.5)
    }

    func testGridCellsWrapAndKeepAnUnsizedInstanceUnsized() {
        let atlas = LoomShaderAtlas()
        XCTAssertNil(atlas.cell(index: 0, glyph: nil))
        atlas.columns = 4
        atlas.rows = 2
        XCTAssertEqual(atlas.cell(index: 6, glyph: nil), LoomAtlasCell(uv: [0.5, 0.5, 0.25, 0.5], size: (0, 0), offset: (0, 0)))
        XCTAssertEqual(atlas.cell(index: 9, glyph: nil), atlas.cell(index: 1, glyph: nil))
        let packed = LoomShaderInstance.pack([LoomShaderInstance(values: values, cell: 6)], shown: [], atlas: atlas)
        XCTAssertEqual(Array(packed[0..<4]), [10, 20, 0, 0])
        XCTAssertEqual(Array(packed[8..<12]), [0.5, 0.5, 0.25, 0.5])
    }

    func testGlyphSizesAndOffsetsAnUnsizedInstance() {
        let glyph = LoomAtlasCell(uv: [0, 0, 0.5, 1], size: (12, 16), offset: (3, -2))
        let atlas = LoomShaderAtlas()
        atlas.glyphCells = ["a": glyph]
        atlas.orderedCells = [glyph]
        XCTAssertEqual(atlas.cell(index: 0, glyph: nil), glyph)
        XCTAssertNil(atlas.cell(index: 1, glyph: nil))
        XCTAssertNil(atlas.cell(index: 0, glyph: "b"))
        var sized = LoomShaderInstance(values: values, glyph: "a")
        let packed = LoomShaderInstance.pack([sized], shown: [], atlas: atlas)
        XCTAssertEqual(Array(packed[0..<4]), [13, 18, 12, 16])
        XCTAssertEqual(Array(packed[8..<12]), [0, 0, 0.5, 1])
        XCTAssertEqual(Array(packed[16..<20]), [-3, -10, 12, 16])
        sized.values[2] = 5
        XCTAssertEqual(Array(LoomShaderInstance.pack([sized], shown: [], atlas: atlas)[0..<4]), [10, 20, 5, 0])
    }
}
