#if canImport(AppKit) && canImport(CoreText)
import AppKit
import XCTest
@testable import LoomCore

final class SpanStyleIdentityTests: XCTestCase {
    private final class Fonts: LoomTextFontProvider {
        private(set) var calls = 0

        func loomTextFont(style: String, weight: String?, size: CGFloat?) -> LoomFont? {
            calls += 1
            return NSFont(name: style == "title" ? "Georgia" : "Menlo", size: size ?? 17)
        }
    }

    private func record(_ fields: [String: Value]) -> Value { .record(LoomRecord(fields)) }

    private func everySpan(_ spans: [Value], _ base: Value, _ fonts: LoomTextFontProvider?) -> LoomTextMeasure.StyleKey? {
        let names = spans.prefix(LoomTextMeasure.spanLimit).compactMap { LoomTextMeasure.styleKey(LoomTextMeasure.spanFontKey(LoomTextMeasure.spanRecord($0), base: base), fonts: fonts) }.map { "\($0.name)@\($0.size)" }
        return names.isEmpty ? nil : LoomTextMeasure.StyleKey(name: names.joined(separator: "|"), size: 0)
    }

    func testTheIdentityIsTheOneOfEverySpan() {
        let styles: [Value?] = [nil, .null, .string(""), .string("title"), .string("body"), .int(3), .string(String(repeating: "x", count: 65))]
        let bases = [Value.null, .int(13)] + styles.map { record($0.map { ["style": $0, "size": .int(15)] } ?? ["size": .int(15)]) }
        var spans: [Value] = [.string("plain"), .null, .int(4)]
        for style in styles {
            for inner in styles {
                var fields: [String: Value] = ["text": .string("a"), "size": .int(11)]
                fields["style"] = style
                fields["font"] = inner.map { record(["style": $0]) }
                spans.append(record(fields))
            }
        }
        spans.append(record(["text": .string("a"), "font": .int(20)]))
        let fonts = Fonts()
        var found = 0
        for base in bases {
            for span in spans {
                let expected = everySpan([span], base, fonts)
                XCTAssertEqual(LoomTextMeasure.spanStyleIdentity([span], base: base, fonts: fonts), expected, "\(span) on \(base)")
                XCTAssertNil(LoomTextMeasure.spanStyleIdentity([span], base: base, fonts: nil))
                found += expected == nil ? 0 : 1
            }
            XCTAssertEqual(LoomTextMeasure.spanStyleIdentity(spans, base: base, fonts: fonts), everySpan(spans, base, fonts))
            let long = Array(repeating: spans, count: LoomTextMeasure.spanLimit / spans.count + 1).flatMap { $0 }
            XCTAssertEqual(LoomTextMeasure.spanStyleIdentity(long, base: base, fonts: fonts), everySpan(long, base, fonts))
        }
        XCTAssertGreaterThan(found, 50)
    }

    func testSpansWithoutAStyleAskForNoFont() {
        let fonts = Fonts()
        let spans = [record(["text": .string("a"), "weight": .string("bold")]), record(["text": .string("b"), "font": record(["size": .int(9)])])]
        XCTAssertNil(LoomTextMeasure.spanStyleIdentity(spans, base: record(["size": .int(13)]), fonts: fonts))
        XCTAssertEqual(fonts.calls, 0)
    }
}
#endif
