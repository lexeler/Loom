#if LOOM_PORTABLE && !canImport(CoreGraphics)
import Foundation
import LoomCore
import XCTest
@testable import LoomUI

final class PortableEditorTextTests: XCTestCase {
    private final class Backend: LoomContextPictureBackend {
        var frames: [CGRect] = []

        func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }
        func image(of ink: LoomInkScene, region: CGRect, scale: CGFloat) -> LoomPixelImage? { nil }

        func image(of text: LoomHostTextLayout, in frame: CGRect, scale: CGFloat) -> LoomPixelImage? {
            frames.append(frame)
            let width = Int((frame.width * scale).rounded()), height = Int((frame.height * scale).rounded())
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            for y in 0 ..< height where CGRect(origin: .zero, size: text.size).contains(CGPoint(x: 0.5, y: frame.minY + (CGFloat(y) + 0.5) / scale)) {
                for x in 0 ..< width { pixels[(y * width + x) * 4 + 3] = 255 }
            }
            return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels)
        }
    }

    private func text(_ content: NSAttributedString, width: CGFloat = 200) -> LoomEditorText {
        let text = LoomEditorText(width: width, padding: 0)
        text.text.setAttributedString(content)
        return text
    }

    private func painted(_ paint: LoomContextPaint, size: CGSize) -> [Bool] {
        let tiles = LoomContextPaintTiles(), width = Int(size.width), height = Int(size.height)
        tiles.plan = paint
        var rows = [Bool](repeating: false, count: height)
        for layer in tiles.layers(size: size, scale: 1, visible: CGRect(origin: .zero, size: size)) {
            guard let image = layer.contents as? LoomPixelImage else { continue }
            for y in 0 ..< image.height where Int(layer.frame.minY) + y < height {
                for x in 0 ..< min(image.width, width) where image.pixels[y * image.bytesPerRow + x * 4 + 3] > 0 { rows[Int(layer.frame.minY) + y] = true }
            }
        }
        return rows
    }

    func testEveryLineHasItsOwnBaseline() throws {
        let text = text(TextEditorSample.joined(TextEditorSample.plain("ab\n", size: 13), TextEditorSample.plain("cd\n", size: 30), TextEditorSample.plain("ef", size: 13)))
        let lines = text.lines
        XCTAssertEqual(text.baseline(at: 0), try XCTUnwrap(text.firstBaseline).y, accuracy: 0.01)
        for line in lines {
            XCTAssertGreaterThan(text.baseline(at: line.range.location), line.used.minY)
            XCTAssertLessThan(text.baseline(at: line.range.location), line.used.maxY)
        }
        XCTAssertGreaterThan(text.baseline(at: 3) - lines[1].used.minY, text.baseline(at: 6) - lines[2].used.minY)
        XCTAssertEqual(text.baseline(at: 1), text.baseline(at: 0))
    }

    func testTheCaretStandsAtEveryEdgeOfALine() {
        let text = text(TextEditorSample.plain("abc\nde\n")), lines = text.lines
        XCTAssertEqual(text.caret(at: 0), CGRect(x: 0, y: lines[0].used.minY, width: 0, height: lines[0].used.height))
        XCTAssertEqual(text.caret(at: 1).minX, text.boxes(of: NSRange(location: 0, length: 1))[0].maxX, accuracy: 0.01)
        XCTAssertEqual(text.caret(at: 3).minX, text.boxes(of: NSRange(location: 0, length: 3))[0].maxX, accuracy: 0.01)
        XCTAssertEqual(text.caret(at: 4), CGRect(x: 0, y: lines[1].used.minY, width: 0, height: lines[1].used.height))
        XCTAssertEqual(text.caret(at: 7).minY, lines[1].used.maxY, accuracy: 0.01)
        XCTAssertEqual(text.caret(at: 7).minX, 0)
        XCTAssertGreaterThan(text.caret(at: 7).height, 0)
        XCTAssertEqual(text.caret(at: 99), text.caret(at: 7))
        XCTAssertEqual(text.caret(at: -1), text.caret(at: 0))
    }

    func testTheCaretOfAnEmptyTextFollowsItsWidth() {
        let text = LoomEditorText(width: 80, padding: 0)
        XCTAssertEqual(text.caret(at: 0).minX, 0)
        XCTAssertGreaterThan(text.caret(at: 0).height, 0)
    }

    func testTheCaretOfARightToLeftTextStartsAtTheRight() {
        let text = text(TextEditorSample.plain("שלום עולם") { $0.alignment = .right }, width: 300)
        XCTAssertEqual(text.caret(at: 0).minX, text.lines[0].used.maxX, accuracy: 0.01)
        XCTAssertEqual(text.caret(at: 9).minX, text.lines[0].used.minX, accuracy: 0.01)
        XCTAssertLessThan(text.caret(at: 2).minX, text.caret(at: 1).minX)
        let broken = self.text(TextEditorSample.plain("שלום\nab") { $0.alignment = .right }, width: 300)
        XCTAssertEqual(broken.caret(at: 0).minX, 300, accuracy: 0.01)
        XCTAssertLessThan(broken.caret(at: 4).minX, broken.caret(at: 3).minX)
        XCTAssertEqual(broken.caret(at: 4).minY, broken.lines[0].used.minY, accuracy: 0.01)
    }

    func testTheHostSizesTheAttachmentsItKnows() throws {
        let content = NSMutableAttributedString(attributedString: TextEditorSample.plain("ab"))
        content.insert(NSAttributedString(string: "\u{FFFC}", attributes: [.font: LoomFont.systemFont(ofSize: 13), .attachment: ["button"] as NSArray]), at: 1)
        let text = text(content), plain = text.usedRect
        text.attachmentBounds = { attachment, fields in
            XCTAssertEqual((attachment as? NSArray)?.firstObject as? String, "button")
            XCTAssertNotNil(LoomFont.attribute(fields[.font]))
            return CGRect(x: 0, y: -4, width: 40, height: 30)
        }
        let box = try XCTUnwrap(text.boxes(of: NSRange(location: 1, length: 1)).first)
        XCTAssertEqual(box.width, 40, accuracy: 0.01)
        XCTAssertGreaterThan(text.usedRect.height, plain.height)
        XCTAssertGreaterThanOrEqual(text.usedRect.maxY - text.baseline(at: 0), 4)
        XCTAssertGreaterThanOrEqual(text.baseline(at: 0), 26)
        XCTAssertEqual(text.caret(at: 2).minX, box.maxX, accuracy: 0.01)
    }

    func testAnEditIsToldAndMovesTheCaret() {
        let text = text(TextEditorSample.plain("ab"))
        var edits = 0
        text.onEdit = { edits += 1 }
        let end = text.caret(at: 2).minX
        text.text.replaceExactly(in: NSRange(location: 2, length: 0), with: TextEditorSample.plain("cd"))
        XCTAssertGreaterThan(edits, 0)
        XCTAssertGreaterThan(text.caret(at: 4).minX, end)
        edits = 0
        text.text.addAttribute(.font, value: LoomFont.systemFont(ofSize: 30), range: NSRange(location: 0, length: 4))
        XCTAssertGreaterThan(edits, 0)
    }

    func testThePaintShowsTheTextAtItsPlaceAndKeepsItsPictures() {
        let backend = Backend()
        LoomPictureBackends.current = backend
        defer { LoomPictureBackends.current = nil }
        let text = text(TextEditorSample.plain("ab\ncd")), height = text.usedRect.maxY, size = CGSize(width: 200, height: 100)
        let rows = painted(.text(LoomContextText(text, at: CGPoint(x: 0, y: 20))), size: size)
        XCTAssertFalse(rows[..<18].contains(true))
        XCTAssertTrue(rows[21 ..< Int(20 + height) - 1].allSatisfy { $0 })
        XCTAssertFalse(rows[(Int(20 + height) + 2)...].contains(true))
        let drawn = backend.frames.count
        _ = painted(.text(LoomContextText(text, at: CGPoint(x: 0, y: 40))), size: size)
        XCTAssertEqual(backend.frames.count, drawn)
        text.setInk(.clear, in: NSRange(location: 0, length: 2))
        _ = painted(.text(LoomContextText(text, at: .zero)), size: size)
        XCTAssertGreaterThan(backend.frames.count, drawn)
    }

    func testOnlyTheShownPartOfALongTextIsDrawn() {
        let backend = Backend()
        LoomPictureBackends.current = backend
        defer { LoomPictureBackends.current = nil }
        let text = text(TextEditorSample.plain(String(repeating: "line\n", count: 400)))
        XCTAssertGreaterThan(text.usedRect.height, 4000)
        _ = painted(.text(LoomContextText(text, at: .zero)), size: CGSize(width: 200, height: 100))
        XCTAssertFalse(backend.frames.isEmpty)
        XCTAssertLessThan(backend.frames.reduce(0) { $0 + $1.height }, 1100)
    }

    func testPicturesInTheTextArePaintedWithIt() throws {
        let image = try XCTUnwrap(LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 0, 255]))
        let paint = LoomContextPaint.text(LoomContextText(LoomEditorText(width: 80, padding: 0), at: CGPoint(x: 0, y: 10), pictures: [(image, CGRect(x: 0, y: 5, width: 20, height: 10))]))
        let rows = painted(paint, size: CGSize(width: 80, height: 40))
        XCTAssertEqual(rows.indices.filter { rows[$0] }, Array(15 ..< 25))
    }
}
#endif
