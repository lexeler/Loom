@testable import LoomCore
import XCTest

final class MeasuredTextsTests: XCTestCase {
    private final class Host: LoomSpanTextLayout {
        private let texts: LoomMeasuredTexts?
        var revision = 0
        private(set) var asked = 0

        init(remembers: Bool = true) {
            texts = remembers ? LoomMeasuredTexts() : nil
        }

        var loomMeasuredTexts: LoomMeasuredTexts? { texts?.current(revision) }

        func loomSpanTextSize(_ spans: Value, style: Style, maxWidth: CGFloat, lineLimit: Int?) -> (size: CGSize, lines: Int)? {
            size(spans, height: Double(style.font.size ?? 13), maxWidth: maxWidth, lineLimit: lineLimit)
        }

        func loomShapedSpanSize(_ spans: Value, font: Value, maxWidth: CGFloat, lineLimit: Int?) -> (size: CGSize, lines: Int)? {
            size(spans, height: Double(LoomTextMeasure.rendererStyle(font)?.font.size ?? 13) + 0.5, maxWidth: maxWidth, lineLimit: lineLimit)
        }

        private func size(_ spans: Value, height: Double, maxWidth: CGFloat, lineLimit: Int?) -> (size: CGSize, lines: Int) {
            asked += 1
            let text = LoomSpans.parse(spans)
            var width = Double(text.string.utf8.reduce(0) { ($0 * 31 + Int($1)) % 1009 }) * height
            for run in text.runs { width += run.size ?? 0 }
            return (CGSize(width: min(width, Double(maxWidth)), height: height), lineLimit ?? 1)
        }
    }

    private func measure(_ host: Host, _ args: [Value], _ name: String = "text.size") -> Value? {
        LoomTextMeasure.hostMeasurement(name, args, layout: host)
    }

    func testTheSameQuestionReachesTheHostOnce() {
        let host = Host()
        let questions: [[Value]] = [
            ["ab"], ["ab", 14], ["ab", ["size": 14]], ["ab", ["size": 14, "weight": "bold"]], ["ab", 14, 80], ["ab", 14, 80, 2],
            [[["text": "ab"]], 14], [[["text": "ab", "size": 20], ["text": "c"]], 14, 80, 2], [[["text": "ab"]], ["size": 14, "rendered": true]],
        ]
        for name in ["text.measure", "text.size", "text.drawingSize"] {
            let before = host.asked
            let first = questions.map { measure(host, $0, name) }
            XCTAssertEqual(host.asked, before + questions.count)
            XCTAssertEqual(questions.map { measure(host, $0, name) }, first)
            XCTAssertEqual(host.asked, before + questions.count)
        }
    }

    func testRandomQuestionsGetTheAnswersOfAHostWithoutAMemory() {
        var random = SystemRandomNumberGenerator()
        let host = Host(), plain = Host(remembers: false)
        let sources: [Value] = [
            "", "ab", "\u{e9}", "e\u{301}", "слово", 7, .null, [], [["text": "ab"]], [["text": "\u{e9}"]], [["text": "e\u{301}"]],
            [["text": "ab", "size": 20], ["text": "c"]], [["text": ""]], ["ab"], [["text": "ab", "image": "photo"]],
        ]
        let fonts: [Value] = [.null, 13, 13.0, 14, .double(.nan), ["size": 14], ["size": 14, "weight": "bold"], ["name": "Menlo-Regular", "size": 14], "bold"]
        let widths: [Value] = [.null, 0, 40, 40.5, -1], limits: [Value] = [.null, 0, 1, 2]
        for _ in 0..<8000 {
            let all = [sources.randomElement(using: &random)!, fonts.randomElement(using: &random)!, widths.randomElement(using: &random)!, limits.randomElement(using: &random)!]
            let args = Array(all.prefix(Int.random(in: 0...4, using: &random)))
            let name = ["text.measure", "text.size", "text.drawingSize"].randomElement(using: &random)!
            XCTAssertEqual(measure(host, args, name), measure(plain, args, name), "\(name) \(args)")
        }
        XCTAssertLessThan(host.asked, plain.asked)
    }

    func testTextsWithOtherLettersOfTheSameLookAreMeasuredApart() {
        let host = Host()
        let questions: [[Value]] = [["\u{e9}", 14], ["e\u{301}", 14], [[["text": "\u{e9}"]], 14], [[["text": "e\u{301}"]], 14]]
        XCTAssertEqual(Set(questions.map { measure(host, $0) }).count, questions.count)
        XCTAssertEqual(host.asked, questions.count)
    }

    func testSpansWithPicturesAreMeasuredEveryTime() {
        let host = Host()
        for name in ["image", "emoji"] {
            let args: [Value] = [.list([.record([name: "photo", "text": "a"])]), 14]
            let before = host.asked
            XCTAssertEqual(measure(host, args), measure(host, args))
            XCTAssertEqual(host.asked, before + 2)
        }
    }

    func testANewRevisionIsMeasuredAgain() {
        let host = Host()
        for revision in [0, 0, 1, 1, 0] {
            host.revision = revision
            _ = measure(host, ["ab", 14])
        }
        XCTAssertEqual(host.asked, 3)
    }

    func testUnusedAnswersLeaveTheMemoryAndUsedOnesStay() throws {
        let host = Host(), capacity = LoomMeasuredTexts.capacity
        func ask(_ index: Int) { _ = measure(host, [.string("text \(index)"), 14]) }
        for index in 0..<(capacity * 5) {
            ask(index)
            if index.isMultiple(of: 100) { ask(0) }
        }
        XCTAssertEqual(host.asked, capacity * 5)
        let texts = try XCTUnwrap(host.loomMeasuredTexts)
        XCTAssertLessThanOrEqual(texts.recent.count, capacity)
        XCTAssertLessThanOrEqual(texts.earlier.count, capacity)
        ask(1)
        XCTAssertEqual(host.asked, capacity * 5 + 1)
    }

    func testLongSourcesAreMeasuredEveryTime() {
        let limit = LoomMeasuredTexts.byteLimit, spans = LoomMeasuredTexts.spanLimit, span: Value = ["text": "a"]
        func text(_ count: Int) -> Value { .string(String(repeating: "x", count: count)) }
        let sources: [(source: Value, calls: Int)] = [
            (text(limit), 1), (text(limit + 1), 2),
            (.list([span, .record(["text": text(limit - 1)])]), 1), (.list([span, .record(["text": text(limit)])]), 2),
            (.list(Array(repeating: span, count: spans)), 1), (.list(Array(repeating: span, count: spans + 1)), 2),
        ]
        for (index, sample) in sources.enumerated() {
            let host = Host()
            for _ in 0..<2 { _ = measure(host, [sample.source, 14]) }
            XCTAssertEqual(host.asked, sample.calls, "\(index)")
        }
    }
}
