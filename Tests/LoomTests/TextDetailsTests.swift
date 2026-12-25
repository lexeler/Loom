#if canImport(AppKit) && canImport(CoreText)
import XCTest
@testable import LoomCore

final class TextDetailsTests: XCTestCase {
    private final class Fonts: LoomTextFontProvider {
        var family = "Georgia"

        func loomTextFont(style: String, weight: String?, size: CGFloat?) -> LoomFont? {
            guard style == "title" else { return nil }
            return LoomFont.named(family, size: size ?? 17)
        }
    }

    private typealias Ask = (_ source: Value, _ font: Value, _ extent: Value, _ fonts: LoomTextFontProvider?) -> Value

    private let queries: [(name: String, ask: Ask)] = [
        ("clusters", { source, font, extent, fonts in LoomTextMeasure.clusterValues(source, font: font, maxWidth: extent, lineLimit: nil, fonts: fonts) }),
        ("cut clusters", { source, font, extent, fonts in LoomTextMeasure.clusterValues(source, font: font, maxWidth: extent, lineLimit: .int(1), fonts: fonts) }),
        ("lines", { source, font, extent, _ in LoomTextMeasure.lineValues(source, font: font, maxWidth: extent) }),
        ("ink", { source, font, extent, _ in LoomTextMeasure.ink(source.text, font: font, scale: extent) }),
        ("font", { _, font, _, _ in LoomTextMeasure.fontMetrics(font) }),
    ]

    private let sources: [Value] = [
        .null, "", 8, "office", "caf\u{e9}", "cafe\u{301}", "Привет, мир", "\u{5e9}\u{5dc}\u{5d5}\u{5dd} 12", "👨‍👩‍👧 family", "one\ntwo",
        [["text": "12"], ["text": ".50", "size": 9]], ["plain", ["text": " styled", "style": "title"]], [["text": "caf\u{e9}"]], [["text": "cafe\u{301}"]],
    ]

    private let fonts: [Value] = [
        .null, 13, .double(.nan), ["size": 13], ["size": 13, "weight": "bold"], ["size": 13, "kern": 2], ["size": 13, "truncation": "middle"],
        ["size": 13, "name": "Menlo-Regular"], ["style": "title"], ["style": "title", "size": 13], ["style": "body"],
    ]

    override func tearDown() {
        LoomTextMeasure.setHostFont(nil)
        super.tearDown()
    }

    func testRememberedAnswersAreThoseOfANewMeasurement() {
        for provider in [Fonts(), nil] {
            for (name, ask) in queries {
                for extent: Value in [.null, 60, 2] {
                    let questions = sources.flatMap { source in fonts.map { (source: source, font: $0) } }
                    let measured = questions.map { question -> Value in
                        LoomTextMeasure.details = TextDetails()
                        return ask(question.source, question.font, extent, provider)
                    }
                    LoomTextMeasure.details = TextDetails()
                    for index in questions.indices {
                        for _ in 0..<2 {
                            XCTAssertEqual(ask(questions[index].source, questions[index].font, extent, provider), measured[index], "\(name) \(questions[index]) \(extent)")
                        }
                    }
                    XCTAssertEqual(questions.map { ask($0.source, $0.font, extent, provider) }, measured, "\(name) \(extent)")
                }
            }
        }
    }

    func testAKnownAnswerIsNotMeasuredAgainUntilTheHostFontChanges() throws {
        let questions = [
            TextDetails.Question(.clusters, "8", font: 13, extent: 40, lineLimit: 1), TextDetails.Question(.lines, "8", font: 13, extent: 40),
            TextDetails.Question(.ink, "8", font: 13, extent: 2), TextDetails.Question(.font, font: 13),
        ]
        func answers() -> [Value] {
            [
                LoomTextMeasure.clusterValues("8", font: 13, maxWidth: 40, lineLimit: 1), LoomTextMeasure.lineValues("8", font: 13, maxWidth: 40),
                LoomTextMeasure.ink("8", font: 13, scale: 2), LoomTextMeasure.fontMetrics(13),
            ]
        }
        for (index, question) in questions.enumerated() { LoomTextMeasure.details.keep(.int(index), for: try XCTUnwrap(question)) }
        XCTAssertEqual(answers(), [0, 1, 2, 3])
        LoomTextMeasure.setHostFont(nil)
        for (index, answer) in answers().enumerated() { XCTAssertNotEqual(answer, .int(index)) }
    }

    func testANamedStyleIsMeasuredAgainWhenItsFontChanges() {
        let provider = Fonts()
        for (source, font) in [("ill", ["style": "title"]), ([["text": "ill", "style": "title"]], 13)] as [(Value, Value)] {
            provider.family = "Georgia"
            let first = LoomTextMeasure.clusterValues(source, font: font, maxWidth: nil, lineLimit: nil, fonts: provider)
            provider.family = "Menlo"
            XCTAssertNotEqual(LoomTextMeasure.clusterValues(source, font: font, maxWidth: nil, lineLimit: nil, fonts: provider), first)
        }
    }

    func testTheMemoryIsBoundedAndUsedAnswersStay() throws {
        for (count, most) in [(1, TextDetails.capacity), (100, TextDetails.recordLimit / 100 + 1)] {
            var details = TextDetails()
            let used = try XCTUnwrap(TextDetails.Question(.font, font: .double(.nan)))
            details.keep(1, for: used)
            for index in 0..<(most * 5) {
                details.keep(.list(Array(repeating: 1, count: count)), for: try XCTUnwrap(TextDetails.Question(.lines, .int(index), font: 13)))
                XCTAssertEqual(details.answer(to: used), 1)
                XCTAssertLessThanOrEqual(details.records, TextDetails.recordLimit)
                XCTAssertLessThanOrEqual(max(details.recent.count, details.earlier.count), most)
            }
            XCTAssertNil(details.answer(to: try XCTUnwrap(TextDetails.Question(.lines, 0, font: 13))))
        }
    }

    func testTheLettersOfAHundredNamesAreKept() throws {
        var details = TextDetails()
        let questions = try (0..<100).map { try XCTUnwrap(TextDetails.Question(.clusters, .int($0), font: 13)) }
        for question in questions { details.keep(.list(Array(repeating: 1, count: 40)), for: question) }
        for question in questions { XCTAssertNotNil(details.answer(to: question)) }
    }

    func testLongTextsAndLongAnswersAreNotKept() throws {
        let span: Value = ["text": "a"]
        XCTAssertNotNil(TextDetails.Question(.clusters, .string(String(repeating: "a", count: TextDetails.byteLimit)), font: 13))
        XCTAssertNil(TextDetails.Question(.clusters, .string(String(repeating: "a", count: TextDetails.byteLimit + 1)), font: 13))
        XCTAssertNotNil(TextDetails.Question(.clusters, .list(Array(repeating: span, count: TextDetails.spanLimit)), font: 13))
        XCTAssertNil(TextDetails.Question(.clusters, .list(Array(repeating: span, count: TextDetails.spanLimit + 1)), font: 13))
        var details = TextDetails()
        for count in [TextDetails.answerLimit, TextDetails.answerLimit + 1] {
            let question = try XCTUnwrap(TextDetails.Question(.clusters, .int(count), font: 13))
            details.keep(.list(Array(repeating: 1, count: count)), for: question)
            XCTAssertEqual(details.answer(to: question) == nil, count > TextDetails.answerLimit)
        }
    }
}
#endif
