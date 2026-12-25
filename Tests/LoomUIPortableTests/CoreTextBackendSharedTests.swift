import XCTest
@testable import LoomCore
@testable import LoomUI

final class CoreTextBackendSharedTests: XCTestCase {
    func testLabelLayoutReusesOnlyWhenEveryKeyMatchesAndReportsGeometry() throws {
        let font = LoomFont.systemFont(ofSize: 13)
        let label = LoomCoreTextBackend.Label("hello world example", font: font, color: .black)
        let other = LoomCoreTextBackend.Label("different text", font: font, color: .black)
        let end = LoomCoreTextBackend.truncation(.end)
        let middle = LoomCoreTextBackend.truncation(.middle)
        let first = LoomCoreTextBackend.LabelLayout(label, lineLimit: 1, truncation: end, width: 120, alignment: .leading)

        XCTAssertTrue(LoomCoreTextBackend.LabelLayout.reusing(first, label, lineLimit: 1, truncation: end, width: 120, alignment: .leading) === first)
        XCTAssertFalse(LoomCoreTextBackend.LabelLayout.reusing(nil, label, lineLimit: 1, truncation: end, width: 120, alignment: .leading) === first)
        XCTAssertFalse(LoomCoreTextBackend.LabelLayout.reusing(first, label, lineLimit: 2, truncation: end, width: 120, alignment: .leading) === first)
        XCTAssertFalse(LoomCoreTextBackend.LabelLayout.reusing(first, label, lineLimit: 1, truncation: middle, width: 120, alignment: .leading) === first)
        XCTAssertFalse(LoomCoreTextBackend.LabelLayout.reusing(first, label, lineLimit: 1, truncation: end, width: 121, alignment: .leading) === first)
        XCTAssertFalse(LoomCoreTextBackend.LabelLayout.reusing(first, label, lineLimit: 1, truncation: end, width: 120, alignment: .center) === first)
        XCTAssertFalse(LoomCoreTextBackend.LabelLayout.reusing(first, other, lineLimit: 1, truncation: end, width: 120, alignment: .leading) === first)

        XCTAssertEqual(first.numberOfLines, 1)
        let line = try XCTUnwrap(first.firstLine)
        XCTAssertEqual(first.firstLineWidth, line.frame.width)
        XCTAssertEqual(line.frame.width, ceil(LoomTypesetter.lineWidth(line.line)))
        XCTAssertGreaterThan(first.firstLineWidth, 0)

        let short = LoomCoreTextBackend.Label("hi", font: font, color: .black)
        let leading = LoomCoreTextBackend.LabelLayout(short, width: 200, alignment: .leading)
        let centered = LoomCoreTextBackend.LabelLayout(short, width: 200, alignment: .center)
        let shortLine = try XCTUnwrap(leading.firstLine?.line)
        XCTAssertEqual(leading.penOffset(shortLine, width: 200), 0, accuracy: 0.01)
        XCTAssertGreaterThan(centered.penOffset(shortLine, width: 200), 10)

        let empty = LoomCoreTextBackend.LabelLayout(.empty, width: 100)
        XCTAssertEqual(empty.numberOfLines, 0)
        XCTAssertNil(empty.firstLine)
        XCTAssertEqual(empty.firstLineWidth, 0)
        XCTAssertEqual(empty.size, .zero)
        XCTAssertEqual(empty.lineHeight, 0)
    }

    func testLabelSharedPropertiesSpansMarkdownAndSpanReplacement() throws {
        XCTAssertEqual(LoomCoreTextBackend.Label.empty.string, "")
        XCTAssertEqual(LoomCoreTextBackend.Label.empty.length, 0)
        XCTAssertNil(LoomCoreTextBackend.Label.empty.firstFont)
        XCTAssertNil(LoomCoreTextBackend.Label.empty.firstColor)

        let font = LoomFont.systemFont(ofSize: 13), bold = LoomFont.boldSystemFont(ofSize: 13)
        let label = LoomCoreTextBackend.Label("hello", font: font, color: .black)
        XCTAssertEqual(label.string, "hello")
        XCTAssertEqual(label.length, 5)
        XCTAssertEqual(label.bridged.string, "hello")
        XCTAssertNotNil(label.firstFont)
        XCTAssertEqual(label.firstColor, .black)

        XCTAssertNil(LoomCoreTextBackend.Label.spans(.list([]), font: FontSpec(size: 13), theme: .light))
        let spanned = try XCTUnwrap(LoomCoreTextBackend.Label.spans(.list([.record(["text": .string("hello")])]), font: FontSpec(size: 13), theme: .light))
        XCTAssertEqual(spanned.string, "hello")

        let marked = LoomCoreTextBackend.Label.markdown("a **b** [c](https://telegram.org)", font: font, boldFont: bold, color: .black, linkColor: .white)
        XCTAssertEqual(marked.string, "a b c")
        XCTAssertEqual(marked.bridged.attribute(.link, at: 4, effectiveRange: nil) as? String, "https://telegram.org")
        XCTAssertEqual(marked.firstColor, .black)
        XCTAssertEqual(marked.foreground(at: 4), .white)

        let span = LoomCoreTextBackend.Label.Span("old", font: font, color: .black, underline: true)
        let keptFont = span.replacingText("new")
        XCTAssertEqual(keptFont.text, "new")
        XCTAssertEqual(keptFont.font, font)
        XCTAssertTrue(keptFont.underline)
        let swappedFont = span.replacingText("bold", font: bold)
        XCTAssertEqual(swappedFont.text, "bold")
        XCTAssertEqual(swappedFont.font, bold)

        var struckSpan = LoomCoreTextBackend.Label.Span("cut", font: font, color: .black)
        struckSpan.strikethrough = true
        let struck = LoomCoreTextBackend.Label(spans: [struckSpan])
        XCTAssertNotNil(struck.bridged.attribute(.strikethroughStyle, at: 0, effectiveRange: nil))
        XCTAssertNil(struck.removingStrikethrough().bridged.attribute(.strikethroughStyle, at: 0, effectiveRange: nil))
    }

    func testCoreTextLayoutGeometryAndTruncationMapping() throws {
        XCTAssertEqual(LoomCoreTextBackend.truncation(0), LoomCoreTextBackend.truncation(.end))
        XCTAssertEqual(LoomCoreTextBackend.truncation(1), LoomCoreTextBackend.truncation(.middle))
        XCTAssertEqual(LoomCoreTextBackend.truncation(2), LoomCoreTextBackend.truncation(.start))
        XCTAssertEqual(LoomCoreTextBackend.truncation(99), LoomCoreTextBackend.truncation(.end))

        let request = LoomTextRequest(text: LoomParsedSpans(plain: "one two three four five"), font: FontSpec(size: 13), maxWidth: 60)
        let layout = try XCTUnwrap(LoomCoreTextBackend.shared.layout(request, palette: LoomTheme.light) as? LoomCoreTextLayout)
        XCTAssertGreaterThan(layout.size.width, 0)
        XCTAssertGreaterThan(layout.size.height, 0)
        XCTAssertGreaterThan(layout.lineHeight, 0)
        XCTAssertGreaterThanOrEqual(layout.lineGeometry.count, 2)

        let firstOrigin = layout.lineGeometry[0].origin
        let secondOrigin = layout.lineGeometry[1].origin
        let hitFirst = try XCTUnwrap(layout.characterIndex(at: CGPoint(x: firstOrigin.x + 4, y: firstOrigin.y)))
        let hitSecond = try XCTUnwrap(layout.characterIndex(at: CGPoint(x: secondOrigin.x + 4, y: secondOrigin.y)))
        XCTAssertLessThan(hitFirst, hitSecond)

        let startOffset = try XCTUnwrap(layout.offset(ofCharacter: 0))
        XCTAssertEqual(startOffset.y, firstOrigin.y, accuracy: 0.01)
        XCTAssertNotNil(layout.offset(ofCharacter: layout.host.string.length))
        XCTAssertNil(layout.offset(ofCharacter: -1))
        XCTAssertNil(layout.offset(ofCharacter: layout.host.string.length + 1))
    }
}
