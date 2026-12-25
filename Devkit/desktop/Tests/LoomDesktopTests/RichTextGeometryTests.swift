@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class RichTextGeometryTests: XCTestCase {
    private var type: Typesetter!

    override func setUpWithError() throws {
        prepareDesktopText()
        type = try Typesetter(palette: Palette(file: nil, name: "light"), images: Images(icons: nil, media: nil))
    }

    private func text(_ source: String) throws -> Element {
        let session = LoomLayoutSession(document: try LoomCompiler.compile("VStack { \(source) }"), measurer: type)
        let root = session.layout(in: CGSize(width: 400, height: 240))
        var label: Element?
        root.forEachDescendant { if $0.kind == .text { label = $0 } }
        return try XCTUnwrap(label)
    }

    func testSpoilerUsesTheLineBoxUntilItsLinkIsRevealed() throws {
        let label = try text(#"Text(spans: [["text": "Public\n"], ["text": "Secret", "link": "open", "spoiler": true]]).font(size: 13).lineHeight(points: 40).textAlign(.center).frame(width: 240)"#)
        let placed = type.placed(label), block = placed.block
        let link = try XCTUnwrap(type.links(label).first)
        guard block.lines == 2 else { return XCTFail("Expected two lines") }
        let baseline = placed.origin.y + CGFloat(block.baselines[1])
        let point = CGPoint(x: link.frame.midX, y: baseline - 35)
        XCTAssertFalse(link.frame.contains(point))
        XCTAssertEqual(type.marks(label, at: point).first?.shown, 0)
        XCTAssertTrue(type.marks(label, at: CGPoint(x: point.x, y: baseline - 39)).isEmpty)
        type.spoilers.reveal(label)
        type.spoilers.time = Spoilers.duration
        XCTAssertTrue(type.marks(label, at: point).isEmpty)
        XCTAssertEqual(type.marks(label, at: CGPoint(x: point.x, y: link.frame.midY)).first?.link, "open")
    }

    func testSpoilerExcludesLineSpacingAndUsesEachLinesDescent() throws {
        let label = try text(#"Text(spans: [["text": "First\n", "spoiler": true], ["text": "Second", "spoiler": true, "size": 24]]).font(size: 16)"#)
        let placed = type.placed(label), block = placed.block
        let height = CGFloat((block.ascent + block.descent).rounded(.down))
        let rects = placed.content.marks.flatMap { type.rects(block, $0) { _ in .zero } }
        guard rects.count == 2, block.lines == 2 else { return XCTFail("Expected two spoiler rectangles") }
        for (line, rect) in rects.enumerated() {
            let metrics = block.lineMetrics[line]
            XCTAssertEqual(rect.minY, CGFloat(block.baselines[line]) - height + 2, accuracy: 0.001)
            XCTAssertEqual(rect.height, height + ceil(metrics.descent - metrics.leading), accuracy: 0.001)
        }
    }

    func testLinksFollowTheFontsOnTheirOwnLines() throws {
        for (title, note) in [("Title", "Note"), ("כותרת", "הערה"), ("Title שלום", "Note שלום")] {
            let label = try text("""
            Text(spans: [["text": "\(title)\\n", "size": 32, "link": "large"], ["text": "\(note)", "size": 10, "link": "small"]])
                .font(size: 18).lineHeight(points: 56).padding(6).textAlign(.center).frame(width: 240)
            """)
            let placed = type.placed(label), block = placed.block, links = placed.content.marks
            guard links.count == 2, block.lines == 2 else { return XCTFail("Expected two linked lines") }
            XCTAssertGreaterThan(block.lineMetrics[0].ascent, block.lineMetrics[1].ascent)
            for (line, link) in links.enumerated() {
                let frame = try XCTUnwrap(type.rects(block, link) {
                    CGPoint(x: placed.origin.x + CGFloat(block.lead($0, width: placed.width, align: placed.align)), y: placed.origin.y)
                }.first)
                let metrics = block.lineMetrics[line], baseline = placed.origin.y + CGFloat(block.baselines[line])
                XCTAssertEqual(frame.minY, baseline - metrics.ascent, accuracy: 0.001)
                XCTAssertEqual(frame.maxY, baseline + metrics.descent, accuracy: 0.001)
                for y in [frame.minY + 0.5, frame.maxY - 0.5] {
                    XCTAssertEqual(type.marks(label, at: CGPoint(x: frame.midX, y: y)).first?.link, link.link)
                }
                XCTAssertTrue(type.marks(label, at: CGPoint(x: frame.midX, y: frame.minY - 2)).isEmpty)
                let letters = try XCTUnwrap(placed.rects(link.start..<link.end).first)
                XCTAssertEqual(letters.minY, baseline - CGFloat(block.ascent), accuracy: 0.001)
                XCTAssertEqual(letters.height, CGFloat(block.ascent + block.descent), accuracy: 0.001)
            }
        }
    }

    func testThousandsOfLinksAreFoundQuickly() throws {
        let document = try LoomCompiler.compile("state source = \"\"\nVStack { Text(source).markdown(.rich) }")
        let source = Value.string(String(repeating: "[a](https://a.b)\n", count: 20_000))
        let label = try XCTUnwrap(LoomLayoutSession(document: document, state: ["source": source], measurer: type).layout(in: CGSize(width: 400, height: 400)).children.first)
        let placed = type.placed(label), marks = placed.content.marks
        XCTAssertEqual(marks.count, 20_000)
        let begun = ContinuousClock.now
        let rects = marks.flatMap { type.rects(placed.block, $0) { _ in .zero } }
        XCTAssertLessThan(ContinuousClock.now - begun, .seconds(1))
        XCTAssertEqual(rects.count, 20_000)
        XCTAssertEqual(rects.map(\.minY), rects.map(\.minY).sorted())
    }

    func testALetterWiderThanItsLineStillAlignsInsideTheBox() throws {
        let label = try text(#"Text("W").font(size: 36).firstLineIndent(2)"#)
        let block = type.block(label, width: 8)
        let width = try XCTUnwrap(block.widths.first)
        XCTAssertGreaterThan(width, 8)
        XCTAssertEqual(block.lead(0, width: 8, align: .start), 2)
        XCTAssertEqual(block.lead(0, width: 8, align: .center) + width / 2, 5, accuracy: 0.001)
        XCTAssertEqual(block.lead(0, width: 8, align: .end) + width, 8, accuracy: 0.001)
    }

    func testNaturalAlignmentKeepsTheRightEdgeOfAWideHebrewLetter() throws {
        let label = try text(#"Text("ש").font(size: 36).textAlign(.natural)"#)
        let block = type.block(label, width: 6)
        let width = try XCTUnwrap(block.widths.first)
        XCTAssertGreaterThan(width, 6)
        XCTAssertEqual(block.lead(0, width: 6, align: .start) + width, 6, accuracy: 0.001)
        let editing = type.block(.init(spans: type.content(label).spans, width: 6, editing: true))
        XCTAssertEqual(editing.lead(0, width: 6, align: .start), 0)
    }

    func testSmoothCenterKeepsHalfPointsWithoutChangingLineBreaks() throws {
        for source in [#"Text("Title\nSubtitle")"#, #"Text(spans: [["text": "Code", "quote": ["id": "q", "header": "Title", "link": "copy"]]])"#] {
            let label = source + ".textAlign(.center)"
            let plain = type.block(try text(label), width: 300)
            let smooth = type.block(try text(label + ".smoothFonts()"), width: 300)
            XCTAssertTrue(plain.layout === smooth.layout)
            let width = Double(plain.size.width) + 31
            for line in 0..<plain.lines {
                let at = plain.lead(line, width: width, align: .center)
                XCTAssertEqual(smooth.lead(line, width: width, align: .center), at - 0.5, accuracy: 0.001)
                XCTAssertEqual(smooth.lead(line, width: width, align: .end), plain.lead(line, width: width, align: .end))
            }
            if !plain.quotes.isEmpty {
                XCTAssertEqual(smooth.shift(width: width, align: .center), 15.5)
                XCTAssertEqual(plain.shift(width: width, align: .center), 16)
            }
        }
    }
}
