@testable import LoomCore
import XCTest

final class GenericRGBTests: XCTestCase {
    private func assertClose(_ got: [Double], _ want: [Int], within steps: Double = 1, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(got.count, 4, file: file, line: line)
        for (value, step) in zip(got, want) { XCTAssertEqual(value * 255, Double(step), accuracy: steps, "\(got.map { $0 * 255 })", file: file, line: line) }
    }

    func testTheSystemPaletteOfMacOSKeepsItsColours() {
        let crayons: [(generic: [Double], sRGB: [Int])] = [
            ([1, 0, 0], [0xff, 0x26, 0x00]), ([0, 1, 0], [0x00, 0xf9, 0x00]), ([0, 0, 1], [0x04, 0x33, 0xff]), ([1, 1, 0], [0xff, 0xfb, 0x00]),
            ([0, 1, 1], [0x00, 0xfd, 0xff]), ([1, 0, 1], [0xff, 0x40, 0xff]), ([1, 0.5, 0], [0xff, 0x93, 0x00]),
            ([0, 0.5, 1], [0x00, 0x96, 0xff]), ([0.5, 0, 1], [0x94, 0x37, 0xff]), ([0.5, 0, 0], [0x94, 0x11, 0x00]),
            ([0.5, 0.5, 0.5], [0x92, 0x92, 0x92]),
        ]
        for crayon in crayons { assertClose(LoomGenericRGB.sRGBComponents(crayon.generic + [1]), crayon.sRGB + [255]) }
    }

    func testAGrayHasTheShadeThatMacOSGivesIt() {
        for (gray, shade) in [(0.07, 0.0886), (0.38, 0.4556), (0.68, 0.735), (0.96, 0.968)] { XCTAssertEqual(LoomGenericRGB.sRGB(gray: gray), shade, accuracy: 0.001) }
        XCTAssertEqual([-1, 0, 1, 2].map(LoomGenericRGB.sRGB), [0, 0, 1, 1])
    }

    func testAColourSurvivesTheWayThereAndBack() {
        for color in [[0.2, 0.5, 0.8, 0.3], [0.9, 0.4, 0.6, 1], [0, 0, 0, 1], [1, 1, 1, 0], [0.01, 0.01, 0.01, 1]] {
            let back = LoomGenericRGB.sRGBComponents(LoomGenericRGB.components(fromSRGB: color))
            for (value, start) in zip(back, color) { XCTAssertEqual(value, start, accuracy: 1e-6) }
        }
    }

    func testHalfwayFromBlackToWhiteIsLighterThanInSRGB() {
        assertClose(ColorRef.blendedComponents([0, 0, 0, 1], [1, 1, 1, 1], 0.5), [146, 146, 146, 255], within: 0.1)
        assertClose(ColorRef.blendedComponents([1, 1, 1, 0], [1, 1, 1, 1], 0.25), [255, 255, 255, 64], within: 0.3)
    }

    func testTheEndsOfABlendAreTheOriginalColours() {
        let blue = [0.0, 0, 1, 1], teal = [0.1, 0.7, 0.7, 0.4]
        for blend in [ColorRef.blendedComponents, ColorRef.blendedHSBComponents] {
            XCTAssertEqual(blend(blue, teal, 0), blue)
            XCTAssertEqual(blend(blue, teal, 1), teal)
            XCTAssertEqual(blend(blue, teal, -2), blue)
            XCTAssertEqual(blend(blue, teal, 3), teal)
        }
    }

    func testAnHSBBlendIsReadAsGenericRGB() {
        let red = [1.0, 0, 0, 1], yellow = [1.0, 1, 0, 1]
        XCTAssertEqual(ColorRef.mixedHSBComponents(red, yellow, 0.5)[1], 0.5, accuracy: 1e-9)
        assertClose(ColorRef.blendedHSBComponents(red, yellow, 0.5), [255, 147, 0, 255])
    }

    func testValuesOutsideTheGamutStayInRange() {
        for color in [LoomGenericRGB.components(fromSRGB: [1.4, -0.2, 0, 1]), LoomGenericRGB.sRGBComponents([-0.5, 1.5, 0, 1])] {
            XCTAssertTrue(color.allSatisfy { $0.isFinite && (0...1).contains($0) })
        }
    }
}
