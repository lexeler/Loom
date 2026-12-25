import LoomCore
import AppKit
import XCTest
@testable import LoomUI

final class TokenizedInputTests: XCTestCase {
    func make(width: CGFloat = 340) -> (NSWindow, LoomTokenizedView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let clear = CGContext(data: nil, width: 26, height: 26, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let style = LoomTokenizedView.Style(background: .white, grayBackground: .lightGray, textColor: .black, grayTextColor: .gray, underSelectColor: .white, accentColor: .blue, accentSelectColor: .systemBlue, redColor: .red, clearImage: clear, placeholder: "Search")
        let view = LoomTokenizedView(frame: NSRect(x: 10, y: 10, width: width, height: 30), style: style)
        view.install(in: window.contentView!)
        return (window, view)
    }

    func tokens(_ titles: [String], from: Int64 = 1) -> [LoomInputToken] {
        titles.enumerated().map { LoomInputToken(id: from + Int64($0.offset), title: $0.element) }
    }

    func inputFrame(_ v: LoomTokenizedView) -> NSRect {
        v.input.frame.offsetBy(dx: -v.frame.minX, dy: -v.frame.minY + v.bounds.minY)
    }

    func visible(_ v: LoomTokenizedView) -> [LoomTokenizedView.TokenLayer] {
        (v.container.sublayers ?? []).compactMap { $0 as? LoomTokenizedView.TokenLayer }.filter { $0.opacity > 0 }
    }

    func testRemovingTheLastTokenWithATitleEvictsItsImage() throws {
        let (window, field) = make()
        defer { window.close() }
        field.addTokens(tokens(["Keep", "Group"]), animated: false)
        let original = try XCTUnwrap(visible(field).first { $0.token.id == 2 }?.title.contents as AnyObject?)
        field.removeTokens([2], animated: false)
        field.addTokens(tokens(["Group"], from: 3), animated: false)
        let replacement = try XCTUnwrap(visible(field).first { $0.token.id == 3 }?.title.contents as AnyObject?)
        XCTAssertFalse(replacement === original)
    }

    func testRemovingOneOfTwoMatchingTitlesKeepsTheSharedImageReusable() throws {
        let (window, field) = make()
        defer { window.close() }
        field.addTokens(tokens(["Group", "Group"]), animated: false)
        let image = try XCTUnwrap(visible(field).first?.title.contents as AnyObject?)
        field.removeTokens([1], animated: false)
        field.addTokens(tokens(["Group"], from: 3), animated: false)
        XCTAssertEqual(visible(field).count, 2)
        for layer in visible(field) {
            XCTAssertTrue(layer.title.contents as AnyObject? === image)
        }
    }

    func testOnlyLineBreaksLeaveTheTextAsItIs() {
        let (window, field) = make()
        defer { window.close() }
        field.setString("hello world")
        field.input.setSelectedRange(NSRange(location: 6, length: 5))
        for breaks in ["\n", "\r\n", "\n\n"] {
            field.input.insertText(breaks, replacementRange: field.input.selectedRange())
            XCTAssertEqual(field.query, "hello world")
        }
        field.input.insertText("a\nb", replacementRange: field.input.selectedRange())
        XCTAssertEqual(field.query, "hello a b")
    }

    func testEmptyFieldShowsThePlaceholderAndKeepsTheMinimumHeight() {
        let (_, v) = make()
        XCTAssertEqual(v.frame.height, 30)
        XCTAssertEqual(v.container.bounds.size, NSSize(width: 340, height: 30))
        XCTAssertEqual(v.placeholder.frame.origin, NSPoint(x: 11, y: 7))
        XCTAssertEqual(v.placeholder.opacity, 1)
        XCTAssertEqual(inputFrame(v), NSRect(x: 5, y: 7, width: 330, height: 16))
    }

    func testTokensWrapWhenTheNextOneOrAThirdOfTheWidthDoesNotFit() {
        let (_, v) = make()
        var heights: [CGFloat] = []
        v.onHeight = { h, _ in heights.append(h) }
        v.addTokens(tokens(["Alice", "Bob Smith", "Charlie Brown"]), animated: false)
        let layers = visible(v)
        XCTAssertEqual(layers.map { $0.frame.minX }, [5, 5 + layers[0].frame.width + 5, 5 + layers[0].frame.width + 5 + layers[1].frame.width + 5])
        XCTAssertTrue(layers.allSatisfy { $0.frame.minY == 4 && $0.frame.height == 22 })
        XCTAssertEqual(inputFrame(v).minY, 33)
        XCTAssertEqual(v.frame.height, 56)
        XCTAssertEqual(heights, [56])
        XCTAssertEqual(v.placeholder.opacity, 0)
    }

    func testHeightIncludesTheInputAtBothWrapBoundaries() {
        let font = NSFont.systemFont(ofSize: 14)
        for title in ["A", "A sufficiently long recipient name"] {
            let token = LoomTokenizedView.line(title, font: font, color: nil, maxWidth: 1000).width + LoomTokenFlow.tokenChrome
            let occupied = token + 4 * LoomTokenFlow.spacing.x
            let width = min(occupied * 3 / 2, occupied + LoomTokenFlow.minimumInputWidth)
            XCTAssertEqual(LoomTokenizedView.height(titles: [title], width: width, font: font), 30)
            XCTAssertEqual(LoomTokenizedView.height(titles: [title], width: width - 1, font: font), 56)
        }
    }

    func testHeightFollowsAllTokensAcrossCappedAndSingleRowLayouts() throws {
        let titles = ["Group 1", "東京", "فريق", "🌿", "Cafe\u{301}", "Group 2", "Group 3", "Group 4"]
        let (window, field) = make(width: 120)
        defer { window.close() }
        field.setTokens(tokens(titles), animated: false)
        for width: CGFloat in [120, 1200, 120] {
            field.frame.size = NSSize(width: width, height: field.frame.height)
            let height = LoomTokenizedView.height(titles: titles, width: width)
            XCTAssertEqual(height, width == 120 ? 108 : 30)
            XCTAssertEqual(field.frame.height, height)
            XCTAssertEqual(visible(field).count, titles.count)
            let last = try XCTUnwrap(field.rect(forToken: Int64(titles.count)))
            if width == 120 { XCTAssertGreaterThan(last.maxY, height) }
            else { XCTAssertLessThanOrEqual(last.maxY, height) }
        }
    }

    func testHeightStopsAt108AndScrollsToTheInput() {
        let (_, v) = make()
        v.addTokens(tokens((0..<16).map { "Participant \($0)" }), animated: false)
        XCTAssertEqual(v.frame.height, 108)
        XCTAssertGreaterThan(v.container.bounds.height, 108)
        XCTAssertEqual(v.bounds.minY, v.container.bounds.height - 108)
    }

    func testDeclarativeTokensScrollToPreviousExtentAndExposeOnlyLiveTokenRects() {
        let (_, v) = make()
        let participants = tokens((0..<16).map { "Participant \($0)" })
        v.setTokens(participants, animated: false)
        XCTAssertEqual(v.bounds.minY, 0)
        let previousExtent = v.container.bounds.height - v.bounds.height
        XCTAssertGreaterThan(previousExtent, 0)

        let newToken = LoomInputToken(id: 4_611_686_018_427_387_911, title: "Another Participant")
        v.setTokens(participants + [newToken], animated: false)
        XCTAssertEqual(v.bounds.minY, previousExtent)
        XCTAssertEqual(v.rect(forToken: newToken.id), visible(v).last?.frame)

        v.removeTokens([newToken.id], animated: true)
        XCTAssertNil(v.rect(forToken: newToken.id))

        v.setTokens(Array(participants.prefix(1)), animated: false)
        XCTAssertEqual(v.bounds.minY, 0)
        XCTAssertNotNil(v.rect(forToken: participants[0].id))
    }

    func testLongTitlesAreTruncatedToTheFieldWidth() {
        let (_, v) = make(width: 200)
        v.addTokens(tokens([String(repeating: "Long name ", count: 10)]), animated: false)
        let width = visible(v).first?.frame.width ?? 0
        XCTAssertLessThanOrEqual(width, 190)
        XCTAssertGreaterThan(width, 170)
    }

    func testBackspaceSelectsThenRemovesAndArrowsMoveTheSelection() {
        let (_, v) = make()
        var reported: [[Int64]] = []
        v.onTokens = { reported.append($0.map(\.id)) }
        v.addTokens(tokens(["A", "B", "C"]), animated: false)
        XCTAssertTrue(v.perform(command: #selector(NSResponder.deleteBackward(_:))))
        XCTAssertEqual(visible(v).map(\.isSelected), [false, false, true])
        XCTAssertTrue(v.perform(command: #selector(NSResponder.moveLeft(_:))))
        XCTAssertEqual(visible(v).map(\.isSelected), [false, true, false])
        XCTAssertTrue(v.perform(command: #selector(NSResponder.moveRight(_:))))
        XCTAssertTrue(v.perform(command: #selector(NSResponder.deleteBackward(_:))))
        XCTAssertEqual(v.tokens.map(\.id), [1, 2])
        XCTAssertEqual(visible(v).map(\.isSelected), [false, false])
        XCTAssertFalse(v.perform(command: #selector(NSResponder.moveRight(_:))))
        XCTAssertEqual(reported, [[1, 2, 3], [1, 2]])
        v.setString("x")
        XCTAssertTrue(v.perform(command: #selector(NSResponder.insertNewline(_:))))
    }

    func testFocusIsReportedBeforeAnythingIsTyped() {
        let (w, v) = make()
        defer { w.close() }
        var focus: [Bool] = []
        v.onFocus = { focus.append($0) }
        v.focus()
        XCTAssertEqual(focus, [true])
        XCTAssertTrue(v.isFocused)
        w.makeFirstResponder(nil)
        XCTAssertEqual(focus, [true, false])
    }

    func testTypingClearsTheSelectionAndHidesThePlaceholder() {
        let (_, v) = make()
        var texts: [String] = []
        v.onText = { texts.append($0) }
        v.addTokens(tokens(["A"]), animated: false)
        v.perform(command: #selector(NSResponder.deleteBackward(_:)))
        v.setString("Hello")
        XCTAssertEqual(visible(v).map(\.isSelected), [false])
        XCTAssertTrue(v.placeholder.isHidden)
        XCTAssertEqual(texts.last, "Hello")
        XCTAssertEqual(v.query, "Hello")
    }

    func testComposedTextHidesThePlaceholderUntilItIsCancelled() {
        let (w, v) = make()
        defer { w.close() }
        let notFound = NSRange(location: NSNotFound, length: 0)
        v.input.setMarkedText("n", selectedRange: NSRange(location: 1, length: 0), replacementRange: notFound)
        XCTAssertTrue(v.placeholder.isHidden)
        v.input.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: notFound)
        XCTAssertFalse(v.placeholder.isHidden)
    }

    func testAnimatedChangesUseLegacyTimings() {
        let (_, v) = make()
        v.addTokens(tokens(["Alice", "Bob"]), animated: false)
        v.addTokens(tokens(["Charlie Brown"], from: 3), animated: true)
        let fresh = visible(v)[2]
        let fade = fresh.animation(forKey: "opacity") as? CABasicAnimation
        XCTAssertEqual(fade?.duration ?? 0, 0.2, accuracy: 0.0001)
        XCTAssertEqual(fade?.timingFunction, CAMediaTimingFunction(name: .easeOut))
        XCTAssertNotNil(fresh.clear.animation(forKey: "opacity"))
        XCTAssertNil(fresh.animation(forKey: "position"))
        XCTAssertNotNil(v.container.animation(forKey: "bounds"))
        XCTAssertNotNil(v.layer.animation(forKey: "bounds"))
        v.removeTokens([1], animated: true)
        XCTAssertNotNil(visible(v).first?.animation(forKey: "position"))
        XCTAssertEqual(v.tokens.map(\.id), [2, 3])
    }

    func testSetTokensDiffsAndFailedTokensTurnRed() {
        let (_, v) = make()
        v.setTokens(tokens(["A", "B", "C"]), animated: false)
        v.setTokens([LoomInputToken(id: 1, title: "A"), LoomInputToken(id: 3, title: "C"), LoomInputToken(id: 4, title: "D")], animated: false)
        XCTAssertEqual(v.tokens.map(\.id), [1, 3, 4])
        v.markAsFailed([3], animated: false)
        XCTAssertEqual(visible(v).map(\.isFailed), [false, true, false])
        XCTAssertEqual(visible(v)[1].backgroundColor, NSColor.red.cgColor)
        v.removeAllFailed(animated: false)
        XCTAssertEqual(visible(v).map(\.isFailed), [false, false, false])
    }

    func testInsertingBetweenExistingTokensReportsTheDisplayedOrder() {
        let (_, field) = make()
        let original = tokens(["A", "B"])
        field.setTokens(original, animated: false)
        var changes: [[Int64]] = []
        field.onTokens = { changes.append($0.map(\.id)) }
        field.setTokens([original[0], LoomInputToken(id: 3, title: "C"), original[1]], animated: true)
        XCTAssertEqual(changes, [[1, 3, 2]])
        XCTAssertTrue(field.perform(command: #selector(NSResponder.deleteBackward(_:))))
        XCTAssertTrue(field.perform(command: #selector(NSResponder.deleteBackward(_:))))
        XCTAssertEqual(changes.last, [1, 3])
    }

    func testAccessibilityListsTokensAndTheInput() {
        let (_, v) = make()
        v.addTokens(tokens(["Alice", "Bob"]), animated: false)
        let children = v.accessibilityChildren(parent: v.host!)
        XCTAssertEqual(children.count, 3)
        XCTAssertEqual((children[0] as? NSAccessibilityElement)?.accessibilityLabel(), "Alice")
        XCTAssertTrue(children[2] as AnyObject === v.input)
        XCTAssertEqual(v.input.accessibilityPlaceholderValue(), "Search")
    }

    func testBatchRemovalPreservesSelectionAndOrder() {
        let (window, v) = make()
        defer { window.close() }
        v.addTokens(tokens(["A", "B", "C", "D", "E"]), animated: false)
        let before = visible(v)
        XCTAssertTrue(v.perform(command: #selector(NSResponder.moveLeft(_:))))
        v.addTooltip(for: 3, text: "Kept")
        var changes: [[Int64]] = []
        v.onTokens = { changes.append($0.map(\.id)) }
        v.removeTokens([4, 2, 4, 99], animated: false)
        v.removeTokens([2, 4], animated: false)
        let kept = visible(v)
        XCTAssertEqual(kept, [before[0], before[2], before[4]])
        XCTAssertEqual(kept.map(\.isSelected), [false, false, true])
        XCTAssertEqual(before[2].toolTip, "Kept")
        XCTAssertNil(before[1].superlayer)
        XCTAssertNil(before[3].superlayer)
        XCTAssertEqual(changes, [[1, 3, 5]])
    }

    func testBatchRemovalDoesNotDetachReaddedTokens() throws {
        let (window, v) = make()
        defer { window.close() }
        v.addTokens(tokens(["A", "B", "C", "D", "E"]), animated: false)
        let original = visible(v)
        let first = try XCTUnwrap(v.accessibilityChildren(parent: v.host!).first as? NSAccessibilityElement)
        var changes: [[Int64]] = []
        v.onTokens = { changes.append($0.map(\.id)) }
        v.removeTokens([1, 3], animated: true)
        v.addTokens(tokens(["New"], from: 1), animated: false)
        XCTAssertEqual(first.accessibilityFrame(), .zero)
        let replacement = try XCTUnwrap(visible(v).last)
        v.removeTokens([2, 4], animated: true)
        v.removeTokens([3, 5], animated: false)
        XCTAssertEqual(visible(v), [replacement])
        XCTAssertEqual(v.rect(forToken: 1), replacement.frame)
        XCTAssertEqual(v.accessibilityChildren(parent: v.host!).count, 2)

        CATransaction.flush()
        let deadline = Date().addingTimeInterval(2)
        while original.contains(where: { $0.superlayer != nil }) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(original.allSatisfy { $0.superlayer == nil })
        XCTAssertEqual(visible(v), [replacement])
        XCTAssertEqual(changes, [[2, 4, 5], [2, 4, 5, 1], [5, 1], [1]])
    }
}
