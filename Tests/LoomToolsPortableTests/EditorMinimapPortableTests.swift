import Foundation
import LoomCompiler
import LoomCore
import LoomUI
import XCTest
@testable import LoomTools

final class EditorMinimapPortableTests: XCTestCase {
    func testDocumentShowsTheViewportAndScrollsFromThePressAndDrag() throws {
        let size = CGSize(width: 68, height: 300)
        let view = LoomView(document: try LoomCompiler.compile(EditorChromeDocuments.minimap, trust: .app),
                            frame: CGRect(origin: .zero, size: size), trust: .app)
        let raster = EditorMinimap.Raster(text: String(repeating: "Text(1)\n", count: 2400), boundsWidth: size.width)
        let layout = EditorMinimap.Layout(renderedLines: raster.lineCount, bounds: size)
        let visible = CGRect(x: 0, y: 200, width: 400, height: 100)
        let images = LoomPickedImages(limit: 1)
        view.images = images
        view.runtime.set("image", .string(images.add(try XCTUnwrap(raster.image(dark: false)))))
        view.runtime.set("contentHeight", .double(layout.contentHeight))
        view.runtime.set("thumb", layout.thumb(documentHeight: 1000, visible: visible, dark: false))
        view.updateNow()
        let thumb = try XCTUnwrap(view.element(id: "minimap.thumb"))
        XCTAssertEqual(view.renderedFrame(thumb), layout.sliderRect(documentHeight: 1000, visible: visible))
        let strip = try XCTUnwrap(view.element(id: "editor.minimap"))
        var positions: [Value] = []
        view.onEmit = { name, args in if name == "scroll" { positions += args } }
        view.runtime.perform(action: try XCTUnwrap(strip.style.onPress), on: strip, arguments: [true, 30, 60])
        view.runtime.perform(action: try XCTUnwrap(strip.style.onDrag), on: strip, arguments: [0, 40, false, 30, 60, 0, 0, true, []])
        XCTAssertEqual(positions.compactMap { $0.asDouble }, [60, 100])
    }

    func testEmptyDocumentAndDefaultWidth() {
        let raster = EditorMinimap.Raster(text: "", boundsWidth: 0)
        var rows = 0
        raster.forEachRow { _, _ in rows += 1 }
        XCTAssertEqual(EditorMinimap.defaultWidth, 68)
        XCTAssertEqual(raster.lineCount, 1)
        XCTAssertEqual(raster.logicalHeight, 15)
        XCTAssertEqual(raster.pixelWidth, 136)
        XCTAssertEqual(raster.pixelHeight, 30)
        XCTAssertEqual(rows, 0)
    }

    func testLineLimitAndBitmapDimensions() {
        let text = Array(repeating: "state x = 1", count: 2400).joined(separator: "\n")
        let base = EditorMinimap.Raster(text: text, boundsWidth: 68)
        let extra = EditorMinimap.Raster(text: text + "\nText(1)", boundsWidth: 68)
        XCTAssertEqual(base.lineCount, 2400)
        XCTAssertEqual(extra.lineCount, 2400)
        XCTAssertEqual(base.logicalHeight, 7212)
        XCTAssertEqual(base.pixelWidth, 136)
        XCTAssertEqual(base.pixelHeight, 4800)
        XCTAssertEqual(base.scaleX, 2, accuracy: 0.0001)
        XCTAssertEqual(base.scaleY, 4800.0 / 7212.0, accuracy: 0.0001)
        let (first, second) = (rows(of: base).0, rows(of: extra).0)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.count, 2400)
    }

    private func rows(of raster: EditorMinimap.Raster) -> ([CGRect], [EditorMinimap.Role]) {
        var rows: ([CGRect], [EditorMinimap.Role]) = ([], [])
        raster.forEachRow { rows.0.append($0); rows.1.append($1) }
        return rows
    }

    func testRowsPreserveBlankLinesGraphemesAndRolePrecedence() throws {
        let source = "\r\n\t Text(\"👩🏽‍💻e\u{301}画\")\r\n\n  state x = \"a\"\n// \"comment\"\r\nword \"x\"\nplain"
        let raster = EditorMinimap.Raster(text: source, boundsWidth: 68)
        let (rects, roles) = rows(of: raster)
        XCTAssertEqual(raster.lineCount, 7)
        XCTAssertEqual(rects.map(\.minY), [9, 15, 18, 21, 24])
        XCTAssertEqual(roles, [.view, .keyword, .comment, .string, .normal])
        let first = try XCTUnwrap(rects.first)
        XCTAssertEqual(first.minX, 8.3, accuracy: 0.0001)
        XCTAssertEqual(first.width, 7.15, accuracy: 0.0001)
    }

    func testLongLineStillDetectsQuoteAndWidthClamp() {
        let raster = EditorMinimap.Raster(text: String(repeating: "a", count: 5000) + "\"x\"\r\n", boundsWidth: 20)
        let (rects, roles) = rows(of: raster)
        XCTAssertEqual(raster.pixelWidth, 96)
        XCTAssertEqual(raster.lineCount, 2)
        XCTAssertEqual(roles, [.string])
        XCTAssertEqual(rects, [CGRect(x: 7, y: 6, width: 34, height: 1.5)])
    }

    func testDiagnosticSliderAndScrollGeometry() {
        let layout = EditorMinimap.Layout(renderedLines: 100, bounds: CGSize(width: 68, height: 156))
        XCTAssertEqual(layout.scaleY, 0.5, accuracy: 0.0001)
        XCTAssertEqual(layout.contentHeight, 156, accuracy: 0.0001)
        XCTAssertNil(layout.diagnosticRect(line: 0))
        XCTAssertEqual(layout.diagnosticRect(line: 1), CGRect(x: 2, y: 3, width: 64, height: 2))
        XCTAssertEqual(layout.diagnosticRect(line: 1000), CGRect(x: 2, y: 153, width: 64, height: 2))
        let slider = layout.sliderRect(documentHeight: 1000, visible: CGRect(x: 0, y: 250, width: 100, height: 200))
        XCTAssertEqual(slider.minX, 2, accuracy: 0.0001)
        XCTAssertEqual(slider.minY, 39, accuracy: 0.0001)
        XCTAssertEqual(slider.width, 64, accuracy: 0.0001)
        XCTAssertEqual(slider.height, 31.2, accuracy: 0.0001)
        XCTAssertEqual(layout.scrollOffset(pointY: 78, documentHeight: 1000, visibleHeight: 200), 400, accuracy: 0.0001)
        XCTAssertEqual(layout.scrollOffset(pointY: -10, documentHeight: 1000, visibleHeight: 200), 0, accuracy: 0.0001)
        XCTAssertEqual(layout.scrollOffset(pointY: 200, documentHeight: 1000, visibleHeight: 200), 800, accuracy: 0.0001)
    }

    private struct Row: Equatable {
        let rect: CGRect
        let role: EditorMinimap.Role
    }

    private func referenceRole(_ text: Substring) -> EditorMinimap.Role {
        if text.hasPrefix("//") { return .comment }
        if text.first?.isUppercase == true { return .view }
        if text.hasPrefix("state ") || text.hasPrefix("component ") || text.hasPrefix("func ") || text.hasPrefix("import ") || text.hasPrefix("on ") || text.hasPrefix("if ") || text.hasPrefix("for ") {
            return .keyword
        }
        if text.contains("\"") { return .string }
        return .normal
    }

    private func assertReference(_ text: String, width: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let raster = EditorMinimap.Raster(text: text, boundsWidth: width)
        let logicalWidth = max(48, Int(width > 0 ? width : 68))
        var count = 1
        for unit in text.utf16 where unit == 10 {
            count += 1
            if count == 2400 { break }
        }
        XCTAssertEqual(raster.lineCount, count, file: file, line: line)
        XCTAssertEqual(raster.pixelWidth, logicalWidth * 2, file: file, line: line)
        XCTAssertEqual(raster.logicalHeight, count * 3 + 12, file: file, line: line)
        XCTAssertEqual(raster.pixelHeight, min((count * 3 + 12) * 2, 4800), file: file, line: line)
        let utf16 = text.utf16, maxCols = CGFloat(logicalWidth - 14)
        var start = utf16.startIndex, expected: [Row] = [], actual: [Row] = []
        for row in 0..<count {
            let separator = utf16[start...].firstIndex(of: 10)
            let end = separator ?? utf16.endIndex
            let units = utf16[start..<end]
            start = separator.map { utf16.index(after: $0) } ?? end
            let lineEnd = separator != nil && units.last == 13 ? units.index(before: end) : end
            let original = units.count <= 4096
                ? String(decoding: units[..<lineEnd], as: UTF16.self)[...]
                : text[units.startIndex..<lineEnd]
            let trimmed = original.drop { $0 == " " || $0 == "\t" }
            guard !trimmed.isEmpty else { continue }
            let indent = min(maxCols - 4, CGFloat(original[..<trimmed.startIndex].utf8.count) * 0.65)
            let span = min(maxCols - indent, max(3, CGFloat(trimmed.count) * 0.65))
            expected.append(Row(rect: CGRect(x: 7 + indent, y: CGFloat(6 + row * 3), width: span, height: 1.5), role: referenceRole(trimmed)))
        }
        raster.forEachRow { actual.append(Row(rect: $0, role: $1)) }
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    func testRowsMatchReferenceAtCopyBoundariesAndUnicode() {
        let mixed = ["", "  ", "\t\t", "\r", "\u{0}\u{7f}", "state x = 1",
                     "component a", "func a", "import a", "on a", "if a", "for a",
                     " Text(\"hello\")", "// \"comment\"", "word \"quote\"",
                     " \u{301}Text", "\t👩🏽‍💻e\u{301}画", "Äpfel", "🇫🇮", "#️⃣",
                     "  \u{200f}مرحبا", "🇺🇸🇩🇪", "\rinside\rline"]
        for n in 4094...4098 {
            let ascii = " " + String(repeating: "a", count: n - 2) + "\""
            let unicode = "\t" + String(repeating: "é", count: n - 2) + "\""
            let source = (mixed + [ascii, unicode, String(repeating: "🧑🏽‍💻", count: 650), ""]).joined(separator: "\r\n")
            let widths: [CGFloat] = [0, 20, 68, 96.8, 320]
            for width in widths {
                assertReference(source, width: width)
                assertReference(source + "\r", width: width)
                assertReference(source as NSString as String, width: width)
            }
        }
    }

    func testRowsMatchReferenceOnRealScreenAndEdits() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let screen = try String(contentsOf: root.appendingPathComponent("Devkit/desktop/fixtures/chatlist.list.loom"), encoding: .utf8)
        assertReference(screen, width: 68)
        assertReference(screen + "\n" + screen, width: 68)
        assertReference(screen.replacingOccurrences(of: "\n", with: "\r\n"), width: 68)

        var source = screen, seed: UInt64 = 0x5EED
        let replacements = ["", " ", "\t", "\n", "\r\n", "//", "state ", "Text", "\"a\"", "👩🏽‍💻", "e\u{301}", " \u{301}", "🇫🇮"]
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        for i in 0..<48 {
            let offset = next(source.count + 1)
            let start = source.index(source.startIndex, offsetBy: offset)
            let end = start == source.endIndex ? start : source.index(after: start)
            source.replaceSubrange(start..<end, with: replacements[next(replacements.count)])
            assertReference(source, width: i.isMultiple(of: 2) ? 68 : 100)
        }
    }
}
