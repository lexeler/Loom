import Foundation
@testable import LoomTools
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

    func testDecodeVariantsLabelReportsAndReply() throws {
        let parsed = try LoomPreviewSheet.decodeVariants(#"[{"theme":"light","label":"Day"},{"theme":"dark","label":"Night"}]"#)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertThrowsError(try LoomPreviewSheet.decodeVariants(#"{"not":"array"}"#))
        XCTAssertThrowsError(try LoomPreviewSheet.decodeVariants("not json"))

        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("preview-variants-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: temp) }
        try Data(#"[{"theme":"both"}]"#.utf8).write(to: temp)
        XCTAssertEqual(try LoomPreviewSheet.decodeVariants(temp.path).count, 1)

        let expanded = try candidates([["theme": "both", "label": "Card"]])
        XCTAssertEqual(LoomPreviewSheet.tileLabel(for: expanded[0], size: CGSize(width: 360, height: 640)), "Card · builtin · light · 360×640 @1.0x")

        let rowA: [[String: Any]] = [["id": "title", "kind": "text", "text": "Hello", "frame": ["x": 0.0, "y": 0.0, "w": 100.0, "h": 20.0]]]
        let rowB: [[String: Any]] = [["id": "title", "kind": "text", "text": "Updated", "frame": ["x": 0.0, "y": 0.0, "w": 100.0, "h": 20.0]]]
        let reports = LoomPreviewSheet.variantReports(for: [("A", rowA), ("B", rowB)])
        XCTAssertEqual((reports[0]["changes"] as? [[String: Any]])?.count, 0)
        XCTAssertGreaterThan((reports[1]["changes"] as? [[String: Any]])?.count ?? 0, 0)

        let layout = try XCTUnwrap(PreviewSheetLayout([PreviewSheetLayout.Pixels(width: 300, height: 200)]))
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("preview-out-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: out) }
        let written = try LoomPreviewSheet.reply(reports: reports, layout: layout, output: out, pngData: png)
        XCTAssertEqual(written["png"] as? String, out.path)
        XCTAssertEqual(try Data(contentsOf: out), png)

        let inline = try LoomPreviewSheet.reply(reports: reports, layout: layout, output: nil, pngData: png)
        let images = try XCTUnwrap(inline["images"] as? [[String: Any]])
        XCTAssertEqual(images.first?["base64"] as? String, png.base64EncodedString())
        XCTAssertThrowsError(try LoomPreviewSheet.reply(reports: reports, layout: layout, output: nil, pngData: Data(count: (2 << 20) + 1)))
    }
}
