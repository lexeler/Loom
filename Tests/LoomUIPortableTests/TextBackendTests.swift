import XCTest
@testable import LoomCore
@testable import LoomUI

final class TextBackendTests: XCTestCase {
    private final class RecordedShaper: LoomTextShaper {
        private let estimated = LoomEstimatedTextShaper()

        func clusters(of text: String, style: LoomClusterStyle) -> [LoomGlyphCluster] {
            guard let sample = TextBackendSample.all.first(where: { $0.text.contains(text) }), let found = sample.text.range(of: text) else {
                return estimated.clusters(of: text, style: style)
            }
            let first = sample.text.distance(from: sample.text.startIndex, to: found.lowerBound)
            return zip(estimated.clusters(of: text, style: style), sample.advances.dropFirst(first)).map { cluster, advance in
                LoomGlyphCluster(range: cluster.range, advance: advance, rightToLeft: cluster.rightToLeft)
            }
        }
    }

    override func setUp() { LoomTextShapers.current = RecordedShaper() }
    override func tearDown() { LoomTextShapers.reset() }

    private func box(_ sample: TextBackendSample, width: CGFloat, lineLimit: Int = 0) throws -> TextBox {
        let key = TextKey(text: "", font: FontSpec(size: 14), lineLimit: lineLimit, align: .start, strike: false, underline: false, spans: .list(sample.spans))
        return try XCTUnwrap(TextSystem(theme: .light).box(for: key, width: width))
    }

    func testBothBackendsBreakAndMeasureTheSameLines() throws {
        for sample in TextBackendSample.all {
            for layout in sample.layouts {
                let box = try box(sample, width: layout.width), note = "\(sample.name) at \(layout.width)"
                XCTAssertEqual(box.lines.count, layout.lines, note)
                XCTAssertEqual(box.lines.map(TextSystem.attributedLineWidth).max() ?? 0, layout.widest, accuracy: 1.5, note)
                XCTAssertEqual(box.lineRanges.reduce(0) { $0 + $1.length }, sample.text.utf16.count, note)
            }
        }
    }

    func testEqualLabelsHaveEqualHashes() {
        let font = LoomTheme.light.font(FontSpec(size: 13))
        let label = LoomCoreTextBackend.Label("A gift", font: font), same = LoomCoreTextBackend.Label("A gift", font: font)
        XCTAssertEqual(label, same)
        XCTAssertEqual(label.hashValue, same.hashValue)
    }

    func testAnEqualLabelBuiltAgainFindsItsTypesetter() throws {
        let text = String(repeating: "a gift with a spoiler ", count: 8)
        let spans = Value.list([.record(["text": .string(text), "weight": .string("bold")])])
        let system = TextSystem(theme: .light)
        for lineLimit in [0, 2, 3, 4] {
            let key = TextKey(text: "", font: FontSpec(size: 14), lineLimit: lineLimit, align: .start, strike: false, underline: false, spans: spans)
            XCTAssertNotNil(system.box(for: key, width: 200))
        }
        XCTAssertEqual(system.typesetterMisses, 1)
    }

    func testAGrowingTextKeepsItsLinesAndBreaksAsAFreshOne() throws {
        func span(_ text: String, bold: Bool = false) -> Value { .record(bold ? ["text": .string(text), "weight": .string("bold")] : ["text": .string(text)]) }
        func box(_ system: TextSystem, _ spans: [Value]) throws -> TextBox {
            try XCTUnwrap(system.box(for: TextKey(text: "", font: FontSpec(size: 14), lineLimit: 0, align: .start, strike: false, underline: false, spans: .list(spans)), width: 220))
        }
        let kept = TextSystem(theme: .light), body = (0..<40).map { span("word\($0) longer text well-known gjpqy ", bold: $0 % 5 == 0) }
        var last = try box(kept, body + [span("first ending")])
        XCTAssertGreaterThan(last.lines.count, 12)
        func change(_ spans: [Value]) throws -> Int {
            let next = try box(kept, spans), fresh = try box(TextSystem(theme: .light), spans)
            XCTAssertEqual(next.lineRanges, fresh.lineRanges)
            XCTAssertEqual(next.origins, fresh.origins)
            XCTAssertEqual(next.size, fresh.size)
            let same = zip(next.lines, last.lines).prefix { $0 === $1 }.count
            last = next
            return same
        }
        let count = last.lines.count
        XCTAssertGreaterThanOrEqual(try change(body + [span("first ending grows")]), count - 2)
        XCTAssertGreaterThan(try change(Array(body.dropLast()) + [span("short")]), 0)
        XCTAssertEqual(try change([span("word0 longer text well-known gjpqy ")] + body.dropFirst().dropLast() + [span("short")]), 0)
    }

    func testLineLimitKeepsTheLineInsideTheWidth() throws {
        for sample in TextBackendSample.all where sample.name != "quote" {
            let box = try box(sample, width: 90, lineLimit: 1)
            XCTAssertEqual(box.lines.count, 1, sample.name)
            XCTAssertTrue(box.truncated, sample.name)
            XCTAssertLessThanOrEqual(box.size.width, 90, sample.name)
        }
    }

    func testLinksCoverTheirGlyphs() throws {
        let sample = try XCTUnwrap(TextBackendSample.all.first { $0.name == "link" })
        let box = try box(sample, width: 110)
        let link = try XCTUnwrap(box.links.first)
        XCTAssertEqual(link.target, "https://telegram.org")
        XCTAssertEqual((sample.text as NSString).substring(with: link.range), "Telegram for macOS")
        let rects = box.glyphRects(for: link.range)
        XCTAssertEqual(rects.count, 2)
        for rect in rects { XCTAssertEqual(box.link(at: CGPoint(x: rect.midX, y: rect.midY)), link.target) }
        XCTAssertNil(box.link(at: CGPoint(x: 1, y: rects[0].midY)))
    }

    func testQuotesFrameTheirLines() throws {
        let sample = try XCTUnwrap(TextBackendSample.all.first { $0.name == "quote" })
        let box = try box(sample, width: 140)
        let frame = try XCTUnwrap(box.quoteFrames.first)
        XCTAssertEqual(box.quoteFrames.count, 1)
        let range = (sample.text as NSString).range(of: sample.runs[1].text)
        let rects = box.glyphRects(for: range)
        XCTAssertGreaterThan(rects.count, 1)
        for rect in rects { XCTAssertTrue(frame.contains(CGPoint(x: rect.midX, y: rect.midY))) }
        XCTAssertFalse(frame.contains(CGPoint(x: 1, y: box.origins[0].y)))
    }

    func testParagraphsWrapThroughTheSameBackend() {
        let label = LoomCoreTextBackend.Label("one two three four five six", font: .systemFont(ofSize: 14), color: .black)
        let shape = TextSystem.shapeAttributedParagraph(label, width: 80, lineLimit: 2)
        XCTAssertEqual(shape.lines.count, 2)
        XCTAssertTrue(shape.truncated)
        XCTAssertLessThanOrEqual(shape.size.width, 80)
    }
}
