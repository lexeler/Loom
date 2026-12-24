import Foundation
@_spi(LoomDesktop) @testable import LoomTools
import XCTest

final class PreviewVariantsTests: XCTestCase {
    private func candidates(_ variants: [[String: Any]], scenarios: LoomScenarioFile? = nil, skins: [String] = ["zinc", "amber"]) throws -> [LoomPreviewSheet.Candidate] {
        try LoomPreviewSheet.candidates(variants, source: "base", scenarios: scenarios, skins: skins) { edits, source in
            source + edits.compactMap { $0["new"] as? String }.joined()
        }
    }

    private func number(_ value: Double) -> NSNumber { NSNumber(value: value) }

    func testSkinsAndThemesExpandInAStableOrder() throws {
        let sheet = try candidates([["skin": "all", "theme": "both", "label": "Card"]])
        XCTAssertEqual(sheet.map(\.label), [
            "Card · builtin · light", "Card · builtin · dark", "Card · amber · light", "Card · amber · dark", "Card · zinc · light", "Card · zinc · dark"
        ])
        XCTAssertEqual(sheet.map(\.skin), ["builtin", "builtin", "amber", "amber", "zinc", "zinc"])
        XCTAssertEqual(sheet.map(\.scenario.theme), ["light", "dark", "light", "dark", "light", "dark"])
    }

    func testAVariantOverridesItsScenario() throws {
        let scenarios = try LoomScenarioFile(json: ["theme": "dark", "width": 320, "height": 200])
        let sheet = try candidates([[:], ["theme": "light", "width": number(500), "scale": number(2)]], scenarios: scenarios)
        XCTAssertEqual(sheet.map(\.scenario.theme), ["dark", "light"])
        XCTAssertEqual(sheet.map(\.scenario.width), [320, 500])
        XCTAssertEqual(sheet.map(\.scenario.height), [200, 200])
        XCTAssertEqual(sheet.map(\.scale), [1, 2])
        XCTAssertThrowsError(try candidates([["scenario": "missing"]], scenarios: scenarios))
    }

    func testEditsApplyToTheirOwnVariant() throws {
        let sheet = try candidates([[:], ["edits": [["new": "+one"], ["new": "+two"]]], [:]])
        XCTAssertEqual(sheet.map(\.source), ["base", "base+one+two", "base"])
        XCTAssertThrowsError(try candidates([["edits": [[String: Any]]()]]))
        XCTAssertThrowsError(try candidates([["edits": "text"]]))
    }

    func testLimitsCountExpandedVariants() throws {
        XCTAssertEqual(try candidates(Array(repeating: ["theme": "both"], count: 6)).count, 12)
        XCTAssertThrowsError(try candidates(Array(repeating: ["theme": "both"], count: 7)))
        XCTAssertEqual(try candidates(Array(repeating: [:], count: 12)).count, 12)
        XCTAssertThrowsError(try candidates(Array(repeating: [:], count: 13)))
        XCTAssertThrowsError(try candidates([]))
    }

    func testUnknownNamesAndSizesOutOfRangeAreRefused() throws {
        for variant: [String: Any] in [["skin": "pink"], ["theme": "sepia"], ["scale": number(0.4)], ["scale": number(3.1)], ["width": number(0)], ["height": number(2049)]] {
            XCTAssertThrowsError(try candidates([variant]), "\(variant)")
        }
        XCTAssertEqual(try candidates([["label": String(repeating: "x", count: 60)]]).first?.label, String(repeating: "x", count: 48) + " · builtin · light")
    }

    func testTheCaptionAddsTheSizeAndTheScale() throws {
        let sheet = try candidates([["label": "Card"], ["theme": "dark", "scale": number(1.5)]])
        XCTAssertEqual(sheet[0].caption(CGSize(width: 320, height: 200.5)), "Card · builtin · light · 320×200 @1.0x")
        XCTAssertEqual(sheet[1].caption(CGSize(width: 400, height: 700)), "builtin · dark · 400×700 @1.5x")
    }
}
