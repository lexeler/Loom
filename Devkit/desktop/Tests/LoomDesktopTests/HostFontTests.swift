#if LOOM_PORTABLE
import LoomCore
import LoomUI
import XCTest

final class HostFontTests: XCTestCase {
    private func spec(_ fields: [String: Value]) -> FontSpec { FontSpec(LoomTextMeasure.font(.record(LoomRecord(fields)))) }

    func testAFontOfTheHostKeepsItsDesign() {
        XCTAssertEqual(["rounded", "serif"].map { spec(["size": .int(20), "design": .string($0)]).design }, ["rounded", "serif"].map { FontSpec.designCode(.string($0)) })
        XCTAssertNil(spec(["size": .int(20)]).designName)
    }

    func testAFontOfTheHostKeepsItsSizeAndWeight() {
        for weight in ["regular", "medium", "semibold", "bold"] {
            let made = spec(["size": .int(17), "weight": .string(weight)])
            XCTAssertEqual(made.size, 17)
            XCTAssertEqual(made.weight, weight)
        }
    }

    func testThePixelsOfAPictureComeBackInTightRows() throws {
        let pixels = (0 ..< 24).map { UInt8($0 % 4 == 3 ? 255 : $0) }, padded = Array(pixels[0 ..< 12]) + [9, 9, 9, 9] + Array(pixels[12 ..< 24]) + [9, 9, 9, 9]
        let image = try XCTUnwrap(LoomPixelImage.made(width: 3, height: 2, bytesPerRow: 16, pixels: padded))
        XCTAssertEqual(LoomBitmap.packedRows(image), pixels)
    }
}
#endif
