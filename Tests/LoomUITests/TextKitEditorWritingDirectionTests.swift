import AppKit
import LoomCore
@testable import LoomUI
import XCTest

final class TextKitEditorWritingDirectionTests: XCTestCase {
    private let notFound = NSRange(location: NSNotFound, length: 0)
    private let font = NSFont.systemFont(ofSize: 13)

    private func makeEditor(width: CGFloat = 320) -> (editor: LoomTextKitEditor, view: LoomView, window: NSWindow) {
        let window = NSWindow(contentRect: NSRect(x: 120, y: 140, width: width, height: 120), styleMask: [.borderless], backing: .buffered, defer: true)
        let view = LoomView(document: Document(nodes: [Node(kind: .spacer)]), trust: .app, usesContextInk: true)
        view.frame = NSRect(x: 0, y: 0, width: width, height: 120)
        window.contentView?.addSubview(view)
        let editor = LoomTextKitEditor(attributes: [.font: font, .foregroundColor: NSColor.black])
        editor.caretBlinkInterval = 0
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.attach(to: view)
        return (editor, view, window)
    }

    private func alignment(_ editor: LoomTextKitEditor, at index: Int) -> NSTextAlignment {
        (editor.textStorage.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)?.alignment ?? .natural
    }

    func testDetectionResolvesTheParagraphDirectionLikeCoreText() {
        XCTAssertFalse(LoomWritingDirection.resolvesRightToLeft("hi و 2026"))
        XCTAssertTrue(LoomWritingDirection.resolvesRightToLeft("سلام hello"))
        XCTAssertTrue(LoomWritingDirection.resolvesRightToLeft("2026 שלום"))
        XCTAssertFalse(LoomWritingDirection.resolvesRightToLeft("\u{2067}שלום\u{2069} hello"))
        XCTAssertFalse(LoomWritingDirection.resolvesRightToLeft(""))
        XCTAssertFalse(LoomWritingDirection.resolvesRightToLeft(String(repeating: "1 ", count: 80) + "abc שלום"))
        XCTAssertTrue(LoomWritingDirection.resolvesRightToLeft(String(repeating: "1 ", count: 80) + "שלום abc"))
    }

    func testParagraphsAlignByTheirWritingDirectionAndTheInterface() {
        let (editor, view, _) = makeEditor()
        editor.alignsParagraphsByWritingDirection = true
        view.insertText("سلام hello", replacementRange: notFound)
        view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        view.insertText("hello سلام", replacementRange: notFound)
        XCTAssertEqual(alignment(editor, at: 0), .right)
        XCTAssertEqual(alignment(editor, at: 12), .natural)
        XCTAssertGreaterThan(editor.caretRect(at: 0).minX, editor.caretRect(at: 4).minX)

        editor.interfaceRightToLeft = true
        XCTAssertEqual(alignment(editor, at: 12), .right)
        XCTAssertEqual((editor.typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.alignment, .right)
        editor.interfaceRightToLeft = false
        XCTAssertEqual(alignment(editor, at: 0), .right)
        XCTAssertEqual(alignment(editor, at: 12), .natural)

        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = .rightToLeft
        editor.textStorage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 11, length: 10))
        XCTAssertEqual(alignment(editor, at: 12), .right)
    }

    func testAnEmptyRightAlignedLineKeepsTheCaretAtTheRightEdge() {
        let (editor, _, _) = makeEditor(width: 300)
        editor.alignsParagraphsByWritingDirection = true
        editor.interfaceRightToLeft = true
        XCTAssertEqual(editor.caretRect(at: 0).maxX, 300, accuracy: 0.5)
        editor.setAttributedText(NSAttributedString(string: "ab\n", attributes: editor.typingAttributes))
        XCTAssertEqual(editor.caretRect(at: 3).maxX, 300, accuracy: 0.5)
        editor.interfaceRightToLeft = false
        editor.setAttributedText(NSAttributedString())
        XCTAssertEqual(editor.caretRect(at: 0).minX, 0, accuracy: 0.5)
    }

    func testAWrappedRightToLeftSelectionLeavesTheStartOfTheLineUnselected() throws {
        let (editor, _, _) = makeEditor(width: 100)
        editor.alignsParagraphsByWritingDirection = true
        editor.setAttributedText(NSAttributedString(string: "שלום עולם שלום עולם שלום עולם", attributes: [.font: font]))
        let firstWord = editor.accessibilityRect(for: NSRange(location: 0, length: 4))
        editor.select(NSRange(location: 5, length: 24))
        let rects = editor.selectionRects()
        XCTAssertGreaterThan(rects.count, 1)
        let firstLine = try XCTUnwrap(rects.first)
        XCTAssertLessThanOrEqual(firstLine.minX, 0)
        XCTAssertFalse(firstLine.contains(CGPoint(x: firstWord.midX, y: firstWord.midY)))
        XCTAssertFalse(editor.pointInSelection(CGPoint(x: firstWord.midX, y: firstWord.midY)))
    }

    func testASelectionAcrossParagraphsExtendsEachLineInItsWritingDirection() throws {
        let (editor, _, _) = makeEditor()
        editor.alignsParagraphsByWritingDirection = true
        editor.setAttributedText(NSAttributedString(string: "hello world\nשלום עולם\nhello", attributes: [.font: font]))
        let hebrewWord = editor.accessibilityRect(for: NSRange(location: 12, length: 4))
        editor.select(NSRange(location: 17, length: 8))
        let hebrewLine = try XCTUnwrap(editor.selectionRects().first)
        XCTAssertLessThanOrEqual(hebrewLine.minX, 0)
        XCTAssertLessThan(hebrewLine.maxX, hebrewWord.midX)

        editor.select(NSRange(location: 6, length: 19))
        let englishLine = try XCTUnwrap(editor.selectionRects().first)
        XCTAssertGreaterThan(englishLine.minX, 0)
        XCTAssertEqual(englishLine.maxX, 320, accuracy: 0.5)
    }

    func testClicksAndDragsOverMixedDirectionTextSelectTheLettersUnderThePointer() throws {
        let (editor, view, window) = makeEditor()
        let text = "hi و 2026"
        editor.setAttributedText(NSAttributedString(string: text, attributes: [.font: font]))
        let line = editor.caretRect(at: 0)
        let arabic = (text as NSString).range(of: "و")
        let glyph = editor.layoutManager.glyphIndexForCharacter(at: arabic.location)
        let arabicLeft = editor.layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: editor.textContainer).minX
        let lineEnd = editor.layoutManager.usedRect(for: editor.textContainer).maxX

        XCTAssertEqual(editor.index(at: CGPoint(x: arabicLeft + 0.5, y: line.midY)), NSMaxRange(arabic))
        XCTAssertEqual(editor.index(at: CGPoint(x: 0.5, y: line.midY)), 0)
        XCTAssertEqual(editor.index(at: CGPoint(x: lineEnd + 20, y: line.midY)), (text as NSString).length)

        func event(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: line.midY), to: nil), modifierFlags: [], timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        for (start, end, length) in [(0.5, lineEnd, 9), (lineEnd, 0.5, 9), (0.5, arabicLeft + 0.5, NSMaxRange(arabic))] {
            editor.select(NSRange(location: 0, length: 0))
            view.mouseDown(with: try event(.leftMouseDown, x: start))
            view.mouseDragged(with: try event(.leftMouseDragged, x: end))
            view.mouseUp(with: try event(.leftMouseUp, x: end))
            XCTAssertEqual(editor.selection, NSRange(location: 0, length: length), "\(start) -> \(end)")
        }
    }

    func testTheCaretOfAnEmptyLineStandsWhereTheContainerPutsTheLine() {
        for start in ["", "one\n"] {
            let container = NSTextContainer(size: CGSize(width: 300, height: 1000))
            container.exclusionPaths = [NSBezierPath(rect: CGRect(x: 0, y: 0, width: 20, height: 1000))]
            let editor = LoomTextKitEditor(attributes: [.font: font], textContainer: container)
            editor.setAttributedText(NSAttributedString(string: start, attributes: [.font: font]))
            let caret = editor.caretRect(at: start.utf16.count)
            XCTAssertEqual(caret.minX, 20 + container.lineFragmentPadding)
            editor.setAttributedText(NSAttributedString(string: start + "M", attributes: [.font: font]))
            XCTAssertEqual(editor.caretRect(at: start.utf16.count).origin, caret.origin)
        }
    }

    func testDraggingAnywhereOverMixedDirectionTextYieldsValidSelections() {
        for text in ["hi و 2026", "  iPhone سلام است 0912-345 ", "iPhone\t ؟ 2026 2026 ", "v2ساعت ساعت ... 0912-345"] {
            for width in [90.0, 160, 320] {
                let (editor, _, _) = makeEditor(width: width)
                editor.setAttributedText(NSAttributedString(string: text, attributes: [.font: font]))
                let height = editor.contentSize.height
                for y in stride(from: 3.0, to: height, by: 7) {
                    for x in stride(from: 0.0, through: width, by: 4) {
                        let index = editor.index(at: CGPoint(x: x, y: y))
                        XCTAssertTrue((0...(text as NSString).length).contains(index), "\(text) \(width) \(x),\(y)")
                    }
                }
            }
        }
    }
}
