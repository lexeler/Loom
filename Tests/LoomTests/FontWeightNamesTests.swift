import XCTest
@testable import LoomCore

final class FontWeightNamesTests: XCTestCase {
    func testEachWeightHasOneNameAndOneNumber() {
        let weights: [LoomFontWeight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
        XCTAssertEqual(LoomFontWeight.names, ["ultraLight", "thin", "light", "regular", "medium", "semibold", "bold", "heavy", "black"])
        XCTAssertEqual(LoomFontWeight.names.map { LoomFontWeight(named: $0) }, weights)
        XCTAssertEqual(weights, weights.sorted())
        XCTAssertEqual(weights.map { $0.name }, LoomFontWeight.names)
        XCTAssertEqual(weights.map { $0.number }, [100, 200, 300, 400, 500, 600, 700, 800, 900])
        XCTAssertEqual(weights.map { LoomFontWeight(number: $0.number) }, weights)
        XCTAssertEqual(LoomFontWeight(named: "unknown"), .regular)
    }

    func testAWeightBetweenTwoNamesTakesTheLighterOne() {
        for (value, name, number) in [(0.35, "semibold", 600), (-1, "ultraLight", 100), (-0.7, "ultraLight", 100), (1, "black", 900)] as [(CGFloat, String, Double)] {
            XCTAssertEqual(LoomFontWeight(rawValue: value).name, name)
            XCTAssertEqual(LoomFontWeight(rawValue: value).number, number)
        }
        XCTAssertEqual([50, 399, 650, 1000].map { LoomFontWeight(number: $0) }, [.ultraLight, .light, .semibold, .black])
    }
}
