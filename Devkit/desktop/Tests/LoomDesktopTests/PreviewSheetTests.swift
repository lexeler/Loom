#if LOOM_CAPTURE && (os(Linux) || os(Windows))
@testable import LoomDesktop
import Foundation
import XCTest

final class PreviewSheetTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var screen: URL { folder.appendingPathComponent("card.loom") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try """
        state wide = false
        ZStack(alignment: .topLeading) {
            Rect().fill("#ff0000").frame(width: wide ? 60 : 20, height: 20).id("bar").onTap { wide = true }
        }.frame(width: 100, height: 80, alignment: .topLeading).background(.background)
        """.write(to: screen, atomically: true, encoding: .utf8)
        try #"{"width": 100, "height": 80, "scenarios": {"wide": {"actions": [{"tap": "bar"}]}}}"#.write(to: folder.appendingPathComponent("card.mock.json"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func sheet(_ variants: String) throws -> (report: [String: Any], labels: [String], picture: TestPNG.Picture) {
        let file = folder.appendingPathComponent("sheet.png")
        try? FileManager.default.removeItem(at: file)
        let options = try Options([screen.path, "--previews", variants, "--shot", file.path])
        let report = try PreviewSheet.save(screen, variants: variants, to: file, options: options)
        let labels = try XCTUnwrap(report["variants"] as? [[String: Any]]).compactMap { $0["label"] as? String }
        return (report, labels, try XCTUnwrap(TestPNG.decode(Data(contentsOf: file))))
    }

    private func isRed(_ picture: TestPNG.Picture, _ x: Int, _ y: Int) -> Bool {
        let color = picture.rgb(x, y)
        return color.r > 240 && color.g < 20 && color.b < 20
    }

    func testThemesScenariosAndScalesFillTheCells() throws {
        let (report, labels, picture) = try sheet(#"[{"theme": "both"}, {"scenario": "wide", "scale": 2, "label": "Wide"}]"#)
        XCTAssertEqual(labels, ["builtin · light · 100×80 @1.0x", "builtin · dark · 100×80 @1.0x", "Wide · builtin · light · 100×80 @2.0x"])
        XCTAssertEqual([picture.width, picture.height], [3 * 306 + 16, 222])
        XCTAssertEqual([report["width"] as? Int, report["height"] as? Int], [picture.width, picture.height])
        XCTAssertEqual(picture.rgb(4, 4).r, 0x24)
        XCTAssertGreaterThan(picture.rgb(200, 100).r, 200)
        XCTAssertLessThan(picture.rgb(506, 100).r, 100)
        XCTAssertTrue(isRed(picture, 120, 50))
        XCTAssertFalse(isRed(picture, 135, 50))
        XCTAssertTrue(isRed(picture, 680, 75))
        XCTAssertTrue(isRed(picture, 785, 75))
        XCTAssertFalse(isRed(picture, 800, 75))
        let label = (16..<200).contains { picture.rgb($0, 22).r > 150 }
        XCTAssertTrue(label)
    }

    func testTheReportNamesWhatDiffersFromTheFirstVariant() throws {
        let variants = try XCTUnwrap(sheet(##"[{}, {"scenario": "wide"}, {"edits": [{"old": "#ff0000", "new": "#0000ff"}]}, {"scale": 0.5}]"##).report["variants"] as? [[String: Any]])
        let changes = variants.map { $0["changes"] as? [[String: Any]] ?? [] }
        XCTAssertTrue(changes[0].isEmpty)
        XCTAssertNotNil(changes[1].first { $0["element"] as? String == "bar" }?["resized"])
        XCTAssertNotNil(changes[2].first { $0["element"] as? String == "bar" })
        XCTAssertTrue(changes[3].isEmpty)
    }

    func testAnimationsHaveEnded() throws {
        try """
        state wide = false
        ZStack(alignment: .topLeading) {
            Rect().fill("#ff0000").frame(width: wide ? 60 : 20, height: 20).animation(.linear(duration: 1)).id("bar").onTap { wide = true }
        }.frame(width: 100, height: 80, alignment: .topLeading).background(.background)
        """.write(to: screen, atomically: true, encoding: .utf8)
        let picture = try sheet(#"[{"scenario": "wide"}]"#).picture
        XCTAssertTrue(isRed(picture, 111 + 55, 50))
    }

    func testAProblemNamesItsVariant() {
        func problem(_ variants: String) -> String {
            do { return "saved \(try sheet(variants).labels)" } catch { return "\(error)" }
        }
        XCTAssertTrue(problem(#"[{}, {"label": "Broken", "edits": [{"old": "Rect()", "new": "Rectt()"}]}]"#).hasPrefix("variant 2, Broken · builtin · light: "))
        XCTAssertTrue(problem(#"[{"width": 2048, "height": 2048, "scale": 2}]"#).hasSuffix("the pictures of the sheet exceed 16 megapixels"))
        XCTAssertEqual(problem("{}"), "--previews needs a JSON list of variants")
        XCTAssertEqual(problem("[]"), "Expected 1 to 12 variants")
        XCTAssertEqual(problem(#"[{"skin": "zinc"}]"#), "Unknown skin or theme")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("sheet.png").path))
    }

    func testTheOptionNeedsAScreenAndAPicture() throws {
        XCTAssertFalse(try Options([screen.path, "--previews", "[]", "--shot", "sheet.png"]).followsSystem)
        for arguments in [["--previews", "[]", "--shot", "a.png"], [screen.path, "--previews", "[]"], [screen.path, "--previews", "[]", "--shot", "a.jpg"],
                          [screen.path, "--previews", "[]", "--shot", "a.png", "--scenario", "wide"], [screen.path, "--previews", "[]", "--shot", "a.png", "--record"]] {
            XCTAssertThrowsError(try Options(arguments), "\(arguments)")
        }
    }
}
#endif
