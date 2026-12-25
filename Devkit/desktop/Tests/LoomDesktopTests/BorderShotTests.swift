@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class BorderShotTests: XCTestCase {
    func testCornerValuesAndInsetLimits() throws {
        XCTAssertNil(LoomCornerGeometry(.null, fallback: 7))
        let corners = try XCTUnwrap(LoomCornerGeometry(["all": 20, "topLeading": 80, "bottomTrailing": -5], fallback: 7))
        let size = CGSize(width: 80, height: 50)
        XCTAssertEqual(corners.fitted(to: size, inset: 5),
                       LoomCornerGeometry(topLeading: 25, topTrailing: 15, bottomLeading: 15, bottomTrailing: 0))
        let mask = corners.fitted(to: size, inset: 5, proportional: true)
        XCTAssertEqual(mask.topLeading + mask.bottomLeading, 50, accuracy: 0.00001)
        XCTAssertEqual(mask.topLeading, 5 * mask.topTrailing, accuracy: 0.00001)
        XCTAssertEqual(mask.bottomTrailing, 0)
        let fallback = try XCTUnwrap(LoomCornerGeometry(["topTrailing": 2], fallback: 7))
        XCTAssertEqual(fallback.topLeading, 7)
        XCTAssertEqual(fallback.topTrailing, 2)
    }

    private func shot(_ source: String, _ steps: String...) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 120, height: 50), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["border.loom", "--scale", "1"] + steps + ["--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testTranslucentSidesPaintEachCornerOnce() throws {
        let box = "Rect().fill(\"#ffffff\").frame(width: 120, height: 50)"
        func sides(_ values: String) throws -> Data {
            try shot(box + ".border(\"#000000\", opacity: 0.5, \(values))")
        }
        let frame = try sides("top: 8, bottom: 8, leading: 8, trailing: 8")
        XCTAssertEqual(frame, try shot(box + ".border(\"#000000\", 8, opacity: 0.5)"))
        let filled = try sides("top: 50")
        XCTAssertEqual(try sides("top: 34, bottom: 36, leading: 80, trailing: 80"), filled)
        XCTAssertEqual(try sides("leading: 80, trailing: 80"), filled)
        let moving = "state on = false\n\(box).border(\"#000000\", opacity: 0.5, top: 34, bottom: 36, leading: on ? 80 : 60).animation(duration: 10).pressOpacity(1).onTap { on = true }"
        XCTAssertEqual(try shot(moving, "--click", "60,25", "--wait", "5"), filled)
        XCTAssertNotEqual(frame, filled)
    }

    func testThickSidesStayInsideTheFrame() throws {
        func tile(_ top: Int) throws -> Data {
            try shot("ZStack { Rect().fill(\"#ffffff\").frame(width: 60, height: 18).border(\"#ff0000\", top: \(top)) }.fillWidth().fillHeight()")
        }
        XCTAssertEqual(try tile(42), try tile(18))
        XCTAssertNotEqual(try tile(9), try tile(18))
    }

    func testStrokeKeyframesRunAlongADashedOrShapedBorder() throws {
        let box = "Rect().fill(\"#ffffff\").frame(width: 100, height: 40)"
        func border(_ modifiers: String, _ tracks: String? = nil) throws -> Data {
            let frames = tracks.map { ".keyframes(\($0), duration: 1, curve: \"linear\").scrub(by: 0.5)" } ?? ""
            return try shot("ZStack { \(box)\(modifiers)\(frames) }.fillWidth().fillHeight()")
        }
        func outline(_ data: String, _ width: Int, _ modifiers: String, corners: String = "") throws -> Data {
            try shot("ZStack {\n\(box)\(corners)\nPath(\"\(data)\").contentMode(\"original\").border(\"#ff0000\", \(width))\(modifiers).frame(width: 100, height: 40)\n}.fillWidth().fillHeight()")
        }
        let dashed = ".border(\"#ff0000\", 4, dash: [12, 8])", sharp = "M2 2 H98 V38 H2 V2 Z"
        XCTAssertEqual(try border(dashed), try outline(sharp, 4, ".dash([12, 8])"))
        XCTAssertEqual(try border(dashed, "lineDashPhase: [0, 14]"), try outline(sharp, 4, ".dash([\"pattern\": [12, 8], \"phase\": 7])"))
        XCTAssertEqual(try border(dashed, "lineDashPhase: [0, 40]"), try border(dashed))
        XCTAssertEqual(try border(dashed, "strokeStart: [0, 0.5], strokeEnd: [0.5, 1]"), try outline(sharp, 4, ".dash([12, 8]).stroke(start: 0.25, end: 0.75)"))
        XCTAssertEqual(try border(dashed, "lineWidth: [4, 12]"), try outline(sharp, 8, ".dash([12, 8])"))
        let cut = "ZStack {\n\(box)\nPath(\"\(sharp)\").contentMode(\"original\").border(\"#ff0000\", 8).dash([12, 8]).frame(width: 100, height: 40)\n}.frame(width: 100, height: 40).clip()"
        XCTAssertEqual(try border(dashed + ".clip()", "lineWidth: [4, 12]"), try shot("ZStack { \(cut) }.fillWidth().fillHeight()"))
        let corners = ".cornerRadius(topLeading: 10, bottomTrailing: 6)", round = "M10 2 L98 2 L98 34 C98 36.2091389992 96.2091389992 38 94 38 L2 38 L2 10 C2 5.5817220016 5.5817220016 2 10 2 Z"
        XCTAssertEqual(try border(corners + ".border(\"#ff0000\", 4)", "strokeEnd: [0, 1]"), try outline(round, 4, ".stroke(end: 0.5)", corners: corners))
        let plain = ".border(\"#ff0000\", 4)"
        XCTAssertEqual(try border(plain, "strokeEnd: [0, 1], lineWidth: [0, 20]"), try border(plain))
    }

    func testZeroLengthIntervalsPreserveDashAndGapParity() throws {
        let box = "Rect().fill(\"#ffffff\").frame(width: 120, height: 50).cornerRadius(16)"
        func border(_ pattern: String) throws -> Data {
            try shot(box + ".border(\"#000000\", 1.5, dash: \(pattern))")
        }
        XCTAssertEqual(try border("[6, 0, 4, 8]"), try border("[10, 8]"))
        XCTAssertEqual(try border("[6, 4, 0, 4]"), try border("[6, 8]"))
        XCTAssertEqual(try border("[6, 0]"), try shot(box + ".border(\"#000000\", 1.5)"))
        XCTAssertEqual(try border("[0, 4]"), try shot(box))
        XCTAssertEqual(try border("[6, 0, 4]"), try border("[10, 10]"))
        XCTAssertNotEqual(try border("[10, 8]"), try border("[6, 4, 8]"))
    }

    func testDashedAndShapedBorderKeyframesMoveAcrossFrames() throws {
        func frame(_ source: String, wait: String) throws -> Data {
            let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 120, height: 120), state: [:])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            XCTAssertTrue(try Desktop.run(screen, Options(["border.loom", "--scale", "1", "--wait", wait, "--shot", file.path])))
            return try Data(contentsOf: file)
        }
        let ants = ##"VStack { Rect().fill("#eeeeee").frame(width: 100, height: 100).border("#000000", 6, dash: [30, 20]).keyframes(lineDashPhase: [0, 50], duration: 1, curve: "linear", repeat: true) }.fillWidth().fillHeight().background("#ffffff")"##
        let a1 = try frame(ants, wait: "0.25"), a2 = try frame(ants, wait: "0.5"), a3 = try frame(ants, wait: "0.75")
        XCTAssertNotEqual(a1, a2)
        XCTAssertNotEqual(a2, a3)
        XCTAssertNotEqual(a1, a3)

        let shaped = ##"VStack { Rect().fill("#eeeeee").frame(width: 100, height: 100).cornerRadius(topLeading: 40, bottomTrailing: 20).border("#000000", 6).keyframes(strokeEnd: [0, 1], duration: 1, curve: "linear") }.fillWidth().fillHeight().background("#ffffff")"##
        let s1 = try frame(shaped, wait: "0.25"), s2 = try frame(shaped, wait: "0.5"), s3 = try frame(shaped, wait: "0.75")
        XCTAssertNotEqual(s1, s2)
        XCTAssertNotEqual(s2, s3)
        XCTAssertNotEqual(s1, s3)
    }
}
