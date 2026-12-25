import Foundation
import XCTest
@testable import LoomCore
#if canImport(AppKit) && canImport(CoreText)
import AppKit
import CoreText
#endif

final class TextFlowTests: XCTestCase {
    private final class FixedShaper: LoomTextShaper {
        var shaped: [String] = []
        var breaks: [Int]?
        var finalAdvance: CGFloat = 10
        var advances: [CGFloat] = []

        func clusters(of text: String, style: LoomClusterStyle) -> [LoomGlyphCluster] {
            shaped.append(text)
            let end = text.utf16.count
            var location = 0
            return text.map { character in
                let length = character.utf16.count
                defer { location += length }
                let isRightToLeft = character.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) }
                let advance = location < advances.count ? advances[location] : location + length == end ? finalAdvance : 10
                return LoomGlyphCluster(range: NSRange(location: location, length: length), advance: advance, rightToLeft: isRightToLeft)
            }
        }

        func lineBreaks(in text: String) -> [Int]? { breaks }
    }

    private let shaper = FixedShaper()

    #if canImport(AppKit) && canImport(CoreText)
    private let font = LoomFont.systemFont(ofSize: 13)
    #else
    private let font = LoomFont(name: "Fixed", size: 13, ascender: 12, descender: -3, capHeight: 9)
    #endif

    private func breaker(_ text: String) -> LoomClusterBreaker {
        LoomClusterText([.init(text, style: LoomClusterStyle(font: font))], shaper: shaper).breaker()
    }

    private func last(_ text: String, from start: Int = 0, width: CGFloat, _ truncation: LoomTextTruncation) -> (shown: String, cut: Range<Int>?) {
        let breaker = breaker(text)
        let count = breaker.count(at: start, width: width)
        let line = breaker.lastLine(at: start, count: count, width: width, truncation: truncation) { self.breaker("…").rest(at: 0) }.line
        let shown = line.glyphs.map { $0.isToken ? "…" : (text as NSString).substring(with: $0.range) }.joined()
        return (shown, line.cut)
    }

    func testFlowWrapsIndentsAndStopsAtTheLimit() {
        let breaker = breaker("one two three four")
        var flow = LoomTextFlow<LoomClusterLine>(grid: LoomLineGrid(height: 15, spacing: 1), width: 75, indent: LoomFirstLineIndent(20))
        flow.wrap(breaker, breakWidth: 75, limit: 2) { start, count, width in
            breaker.lastLine(at: start, count: count, width: width, truncation: .end) { self.breaker("…").rest(at: 0) }
        }
        XCTAssertEqual(flow.lines.map(\.characterRange), [NSRange(location: 0, length: 4), NSRange(location: 4, length: 14)])
        XCTAssertEqual(flow.origins, [CGPoint(x: 20, y: 13), CGPoint(x: 0, y: 29)])
        XCTAssertTrue(flow.truncated)
        XCTAssertEqual(flow.lines[1].cut, 10..<18)
        XCTAssertEqual(flow.truncationSource?.metrics.width, 140)
        XCTAssertEqual(flow.size, CGSize(width: 70, height: 32))
        var clipped = LoomTextFlow<LoomClusterLine>(grid: LoomLineGrid(ascent: 12, descent: 3, fixedHeight: 20), width: 45)
        clipped.wrap(breaker, breakWidth: 45, limit: 1, clips: true) { _, _, _ in XCTFail("A clipped line is not shortened"); return (breaker.rest(at: 0), breaker.rest(at: 0)) }
        XCTAssertTrue(clipped.truncated)
        XCTAssertNil(clipped.lines[0].cut)
        XCTAssertEqual(clipped.origins, [CGPoint(x: 0, y: 14.5)])
        clipped.align(.end)
        XCTAssertEqual(clipped.origins[0].x, 0)
        let empty = LoomTextFlow<LoomClusterLine>(grid: LoomLineGrid(height: 15, spacing: 1), width: 45)
        XCTAssertEqual(empty.size, CGSize(width: 0, height: 16))
    }

    func testBalancedTextIsFoundInABoxOfAnyWidth() {
        let text = "one two three four five six", breaker = breaker(text)
        func lines(_ width: CGFloat) -> Int {
            var start = 0, lines = 0
            while start < text.count {
                start += breaker.count(at: start, width: width)
                lines += 1
            }
            return lines
        }
        for tenths in 300...2800 {
            let width = CGFloat(tenths) / 10, balanced = breaker.balancedWidth(width)
            XCTAssertLessThanOrEqual(balanced, width)
            XCTAssertEqual(lines(balanced), lines(width), "\(width) -> \(balanced)")
        }
    }

    func testLinesNameTheWidthsThatKeepTheirBreaks() {
        func lines(_ breaker: LoomClusterBreaker, _ width: CGFloat) -> [NSRange] {
            var start = 0, lines: [NSRange] = []
            while start < breaker.length {
                lines.append(NSRange(location: start, length: breaker.count(at: start, width: width)))
                start = NSMaxRange(lines[lines.count - 1])
            }
            return lines
        }
        func widths(_ text: String, _ width: CGFloat) -> Range<CGFloat>? {
            let breaker = breaker(text)
            return breaker.widths(keeping: lines(breaker, width), at: width)
        }
        XCTAssertEqual(widths("one two three four", 75), 70..<100)
        XCTAssertEqual(widths("one two three four", 180), 180..<CGFloat.infinity)
        XCTAssertEqual(widths("one two\nthree", 75), 70..<CGFloat.infinity)
        XCTAssertEqual(widths("one two-three", 100), 80..<130)
        XCTAssertNil(widths("one two three", 45))
        XCTAssertNil(widths("one\ttwo three", 100))
        XCTAssertEqual(widths("a b b\u{A0}", 80), 60..<CGFloat.infinity)
        XCTAssertEqual(widths("a b b \u{A0} ", 80), 70..<CGFloat.infinity)
        XCTAssertEqual(widths("a b b ", 80), 50..<CGFloat.infinity)
        shaper.advances = [10, 10, -12, 8, 6]
        shaper.breaks = [2, 5]
        XCTAssertEqual(lines(breaker("a bcd"), 21).map(\.length), [2, 3])
        XCTAssertEqual(lines(breaker("a bcd"), 14).map(\.length), [2, 3])
        XCTAssertNil(widths("a bcd", 21))
        shaper.advances = []
        for (text, breaks) in [("one two three four five six", nil), ("one  two\n\nthree - four-five", nil), ("日本語、テキスト one 日本", nil), ("שלום one two עולם", nil),
                               ("a bc def ghij klmno pq r", nil), ("one two :) a bc  ! def ... gh", [4, 11, 13, 19, 27, 29]), ("( a ) bc / d", [6, 11, 12])] {
            shaper.breaks = breaks
            let breaker = breaker(text), all = (0...300).map { CGFloat($0) }.map { ($0, lines(breaker, $0)) }
            for (width, kept) in all {
                guard let range = breaker.widths(keeping: kept, at: width) else { continue }
                for (other, lines) in all where range.contains(other) || breaks == nil {
                    XCTAssertEqual(range.contains(other), lines == kept, "\(text) \(width) \(other)")
                }
                if range.upperBound < .infinity { XCTAssertNotEqual(lines(breaker, range.upperBound), kept, "\(text) \(width)") }
            }
        }
    }

    func testALineEndsAfterTheBlankThatDoesNotFit() {
        shaper.breaks = [4, 11, 12]
        for text in ["one two :) x", "one two\t:) x"] {
            let breaker = breaker(text), isTab = text.contains("\t")
            XCTAssertEqual(breaker.suggestedCount(at: 0, width: 70), 8)
            XCTAssertEqual(breaker.suggestedCount(at: 0, width: isTab ? 90 : 80), 4)
            XCTAssertEqual(breaker.suggestedCount(at: 4, width: 30), 4)
            XCTAssertEqual(breaker.suggestedCount(at: 8, width: 20), 3)
        }
        shaper.breaks = [4, 13, 14]
        XCTAssertEqual(breaker("one two \u{A0} :) x").suggestedCount(at: 0, width: 70), 10)
        shaper.breaks = [4, 11, 12]
        XCTAssertEqual(breaker("one two\u{A0}:) x").suggestedCount(at: 0, width: 70), 4)
        XCTAssertEqual(breaker("one two\u{202F}:) x").suggestedCount(at: 0, width: 70), 4)
    }

    func testTheLastLineShortensLikeCoreText() {
        XCTAssertEqual(last("one two three", width: 55, .end).shown, "one…")
        XCTAssertEqual(last("one two three", width: 55, .end).cut, 3..<13)
        XCTAssertEqual(last("one two three", width: 65, .start).shown, "…three")
        XCTAssertEqual(last("one two three", width: 75, .start).cut, 0..<8)
        XCTAssertEqual(last("abcdefgh", width: 60, .middle).shown, "ab…gh")
        XCTAssertEqual(last("ab\ncd", width: 200, .end).shown, "ab…")
        XCTAssertEqual(last("ab \ncd", width: 200, .end).cut, 2..<3)
        XCTAssertEqual(last("abcdef\ngh", width: 45, .end).shown, "abc…")
        XCTAssertEqual(last("x\nab\ncd", from: 2, width: 200, .end).cut, 4..<4)
        XCTAssertNil(last("abc", width: 5, .end).cut)
        XCTAssertEqual(last("abc", width: 5, .end).shown, "a")
    }

    func testBreakingInsideAWordFitsTheFinalFormOfTheLastGlyph() {
        shaper.finalAdvance = 18
        let text = breaker("abcdef")
        var flow = LoomTextFlow<LoomClusterLine>(grid: LoomLineGrid(height: 15, spacing: 1), width: 30)
        flow.wrap(text, breakWidth: 30) { _, _, _ in fatalError() }
        XCTAssertEqual(flow.lines.map { $0.characterRange.length }, [2, 2, 2])
        XCTAssertEqual(flow.lines.map(\.flowWidth), [28, 28, 28])
    }

    func testRunsThatOnlyDifferInInkAreShapedTogether() {
        var struck = LoomClusterStyle(font: font), wide = LoomClusterStyle(font: font), image = LoomClusterStyle(font: font), other = LoomClusterStyle(font: font)
        struck.strikethrough = true
        wide.kern = 2
        image.attachment = 24
        other.face = 1
        let text = LoomClusterText([.init("ab", style: LoomClusterStyle(font: font)), .init("cd", style: struck), .init("ef", style: wide),
                                    .init("🙂x", style: image), .init("gh", style: other)], shaper: shaper)
        let line = text.breaker().rest(at: 0)
        XCTAssertEqual(shaper.shaped, ["abcd", "ef", "gh"])
        XCTAssertEqual(line.glyphs.map(\.style.strikethrough), [false, false, true, true, false, false, false, false, false])
        XCTAssertEqual(line.glyphs[6].range, NSRange(location: 6, length: 3))
        XCTAssertEqual(line.metrics.width, 104)
    }

    func testAnIndentFromTheRightMirrorsTheLines() {
        let breaker = breaker("one two three four")
        func flow(_ align: Align, fromRight: Bool) -> LoomTextFlow<LoomClusterLine> {
            var flow = LoomTextFlow<LoomClusterLine>(grid: LoomLineGrid(height: 15, spacing: 1), width: 95, indent: LoomFirstLineIndent(20, in: 95, fromRight: fromRight))
            flow.wrap(breaker, breakWidth: 95) { _, _, _ in fatalError() }
            flow.align(align)
            return flow
        }
        for (align, mirrored) in [(Align.start, Align.end), (.center, .center), (.end, .start)] {
            let left = flow(align, fromRight: false), right = flow(mirrored, fromRight: true)
            XCTAssertEqual(right.size, left.size)
            XCTAssertEqual(right.lines.map(\.characterRange), left.lines.map(\.characterRange))
            XCTAssertEqual(right.origins.map(\.x), zip(left.lines, left.origins).map { left.size.width - $1.x - $0.flowWidth })
        }
        let left = flow(.start, fromRight: false), trailing = flow(.end, fromRight: false)
        XCTAssertEqual(left.origins.map(\.x), [20, 0, 0])
        XCTAssertEqual(trailing.origins.map(\.x), trailing.lines.map { trailing.size.width - $0.flowWidth })
    }

    func testAnIndentLeavesAPointForTheLine() {
        XCTAssertEqual(LoomFirstLineIndent(60, in: 24).left, 23)
        XCTAssertEqual(LoomFirstLineIndent(60, in: 24, fromRight: true).left, 0)
        XCTAssertEqual(LoomFirstLineIndent(60, in: 24, fromRight: true).free(0, 23), 0)
        XCTAssertEqual(LoomFirstLineIndent(60, in: 24, fromRight: true).free(1, 23), 23)
        XCTAssertEqual(LoomFirstLineIndent(60, in: 0).width, 0)
    }

    func testReusedLineKeepsItsDirectionWhenWrappingResumes() {
        let text = breaker("אבhello")
        var flow = LoomTextFlow<LoomClusterLine>(grid: LoomLineGrid(height: 15, spacing: 1), width: 75)
        let kept = text.line(at: 0, count: 2)
        flow.reuse([kept], widths: [kept.flowWidth], next: 2)
        flow.wrap(text, breakWidth: 75) { start, _, _ in
            let line = text.rest(at: start)
            return (line, line)
        }
        flow.align(.start, natural: true)
        XCTAssertEqual(flow.lines.map(\.characterRange), [NSRange(location: 0, length: 2), NSRange(location: 2, length: 5)])
        XCTAssertEqual(flow.origins, [CGPoint(x: 30, y: 13), CGPoint(x: 0, y: 29)])
    }

    func testAForcedBreakAdvancesByAWholeClusterEvenWithoutRoom() {
        let text = "A👨🏽‍💻e\u{301}🇬🇧B"
        let breaker = breaker(text)
        for width: CGFloat in [-1, 0, 1] {
            var flow = LoomTextFlow<LoomClusterLine>(grid: LoomLineGrid(height: 15, spacing: 1), width: width)
            flow.wrap(breaker, breakWidth: width) { _, _, _ in fatalError() }
            XCTAssertEqual(flow.lines.map { $0.characterRange.length }, text.map { $0.utf16.count })
        }
    }

    func testTheShaperCanChooseTheBreaks() {
        shaper.breaks = [3, 6]
        let breaker = breaker("abcdef")
        XCTAssertEqual(breaker.count(at: 0, width: 45), 3)
        XCTAssertEqual(breaker.count(at: 3, width: 45), 3)
        XCTAssertEqual(shaper.shaped, ["abcdef"])
        XCTAssertEqual(breaker.balancedWidth(45), 30)
    }

    func testNoSpaceStandsBesideTheEllipsis() {
        let cases: [(String, CGFloat, LoomTextTruncation, String)] = [
            ("abc defg hij", 90, .middle, "abc…hij"), ("abc defg hij", 90, .end, "abc defg…"), ("abc defg hij", 100, .start, "…defg hij"),
            ("abc defg hij", 70, .middle, "abc…hij"), ("abc defg hij", 30, .middle, "a…j"), ("a      b", 70, .middle, "a…b"),
            ("ab 🔥 cd 🔥 ef", 90, .middle, "ab 🔥…🔥 ef"), ("אבג דהוז חטי", 90, .middle, "יטח…גבא"), ("אבג long חטי", 90, .middle, "יטח…גבא"),
        ]
        for (text, width, truncation, expected) in cases {
            let line = breaker(text).lastLine(at: 0, count: 1, width: width, truncation: truncation) { breaker("…").rest(at: 0) }.line
            let shown = line.glyphs.map { $0.isToken ? "…" : (text as NSString).substring(with: $0.range) }.joined()
            XCTAssertEqual(shown, expected, "\(truncation) \(width) \(text)")
            XCTAssertEqual(line.flowWidth, CGFloat(expected.count) * 10, "\(truncation) \(width) \(text)")
        }
    }

    #if canImport(AppKit) && canImport(CoreText)
    private final class CoreTextShaper: LoomTextShaper {
        func clusters(of text: String, style: LoomClusterStyle) -> [LoomGlyphCluster] {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: style.font]))
            let source = text as NSString, runs = line.directionRuns
            return line.clusters(in: source).map { cluster in
                LoomGlyphCluster(range: source.rangeOfComposedCharacterSequence(at: cluster.location), advance: cluster.extent.maxX - cluster.extent.minX,
                                 rightToLeft: runs.contains { $0.isRightToLeft && NSLocationInRange(cluster.location, $0.range) })
            }.sorted { $0.range.location < $1.range.location }
        }
    }

    private let texts = [
        "Plain text that is long enough to wrap onto a second and a third line, so that layout is visible.",
        "Read well-known words (twice), then stop: 12.45, 3/4 and 50% are numbers.",
        "one  two   three    four     five",
        "First paragraph is short\nSecond one is longer than the first\n\nLast",
        "日本語のテキストは単語の間に空白がなくても折り返します",
        "Family 👩‍👩‍👧 and 👋🏽 stay whole in résumé lines",
        "Donaudampfschifffahrtsgesellschaftskapitän",
        "שלום עולם זה טקסט ארוך מספיק כדי לעבור שורה",
    ]

    func testPortableLinesMatchCoreText() {
        for text in texts {
            let string = NSAttributedString(string: text, attributes: [.font: font])
            let native = LoomTypesetter.Breaker(CTTypesetterCreateWithAttributedString(string), length: string.length)
            let portable = LoomClusterText([.init(text, style: LoomClusterStyle(font: font))], shaper: CoreTextShaper()).breaker()
            for width in stride(from: 40, through: 400, by: 7) {
                var left = LoomTextFlow<CTLine>(grid: LoomLineGrid(height: 15, spacing: 1), width: CGFloat(width))
                var right = LoomTextFlow<LoomClusterLine>(grid: LoomLineGrid(height: 15, spacing: 1), width: CGFloat(width))
                left.wrap(native, breakWidth: CGFloat(width)) { _, _, _ in fatalError() }
                right.wrap(portable, breakWidth: CGFloat(width)) { _, _, _ in fatalError() }
                XCTAssertEqual(right.lines.map(\.characterRange), left.lines.map(\.characterRange), "\(text) \(width)")
                XCTAssertEqual(right.size.width, left.size.width, accuracy: 1, "\(text) \(width)")
            }
        }
    }

    func testPortableTruncationMatchesCoreText() {
        let modes: [(LoomTextTruncation, CTLineTruncationType)] = [(.end, .end), (.start, .start), (.middle, .middle)]
        for text in texts where !text.contains("\n") {
            let attributes: [NSAttributedString.Key: Any] = [.font: font]
            let native = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
            let shaper = CoreTextShaper(), style = LoomClusterStyle(font: font)
            let portable = LoomClusterText([.init(text, style: style)], shaper: shaper).breaker()
            for width in stride(from: 40, through: 400, by: 7) where native.flowWidth >= CGFloat(width) {
                for (mode, type) in modes {
                    let expected = CTLineCreateTruncatedLine(native, Double(width), type, token)!
                    let line = portable.lastLine(at: 0, count: 1, width: CGFloat(width), truncation: mode) {
                        LoomClusterText([.init("…", style: style)], shaper: shaper).breaker().rest(at: 0)
                    }.line
                    let letter: CGFloat = 16, isRightToLeft = expected.containsRightToLeft
                    XCTAssertEqual(line.flowWidth, expected.flowWidth, accuracy: mode == .middle ? letter * 2 : isRightToLeft ? letter : 1, "\(mode) \(width) \(text)")
                    XCTAssertLessThanOrEqual(line.flowWidth, CGFloat(width), "\(mode) \(width) \(text)")
                    XCTAssertEqual(line.cut?.lowerBound == 0, mode == .start)
                    XCTAssertEqual(line.cut?.upperBound == text.utf16.count, mode == .end)
                }
            }
        }
    }

    func testAnEllipsisInTheMiddleHasNoSpaceBesideItAsInCoreText() throws {
        let shaper = CoreTextShaper(), style = LoomClusterStyle(font: font), attributes: [NSAttributedString.Key: Any] = [.font: font]
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        for text in ["Annual report 2024 (final).pdf", "Договор № 15 от 25.12.2024.png", "Anna Kowalska – Support", "Family  🔥  (Work)", "안녕하세요 내일 역에서 만나요", "one two three four five six"] {
            let native = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            let portable = LoomClusterText([.init(text, style: style)], shaper: shaper).breaker()
            for width in stride(from: 30, to: Int(native.flowWidth), by: 1) {
                let expected = try XCTUnwrap(CTLineCreateTruncatedLine(native, Double(width), .middle, token))
                let line = portable.lastLine(at: 0, count: 1, width: CGFloat(width), truncation: .middle) {
                    LoomClusterText([.init("…", style: style)], shaper: shaper).breaker().rest(at: 0)
                }.line
                XCTAssertEqual(line.flowWidth, expected.flowWidth, accuracy: 0.01, "\(width) \(text)")
                let cut = try XCTUnwrap(line.cut), units = Array(text.utf16)
                XCTAssertNotEqual(units[..<cut.lowerBound].last, 0x20, "\(width) \(text)")
                XCTAssertNotEqual(units[cut.upperBound...].first, 0x20, "\(width) \(text)")
            }
        }
    }

    func testTheEllipsisOfAMixedLineStandsWhereCoreTextPutsIt() {
        let shaper = CoreTextShaper(), style = LoomClusterStyle(font: font), attributes: [NSAttributedString.Key: Any] = [.font: font]
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        var compared = 0
        for text in ["אבגדה - long title", "long title - אבגדה וזחט", "אבגדה long title וזחט", "long title 123 אבגדה וזחט", "אבגדה וזחט 12345678 90", "אבגדה 123 אבג", "price אבגדה 12-34", "Order אבג דהו 2024 - 15", "Order אבג דהו 2024 end", "אבגדהוז-ab", "abcdef 12 אבג דה 34", "אב 1234567 גד", "ab אבגדהו cd", "Total שלום 250", "Order אבגדהוז 12", "Paid to אבגדהוז 2024", "הזמנה 20245678 בדרך אליכם", "12 קבצים נמחקו מתוך 34", "3 הודעות חדשות 15"] {
            let native = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            let portable = LoomClusterText([.init(text, style: style)], shaper: shaper).breaker()
            func shown(_ width: Int, _ type: CTLineTruncationType) -> String {
                var result = ""
                for run in CTLineGetGlyphRuns(CTLineCreateTruncatedLine(native, Double(width), type, token)!) as! [CTRun] {
                    let count = CTRunGetGlyphCount(run)
                    var indices = [CFIndex](repeating: 0, count: count), glyphs = [CGGlyph](repeating: 0, count: count)
                    CTRunGetStringIndices(run, CFRange(), &indices)
                    CTRunGetGlyphs(run, CFRange(), &glyphs)
                    let face = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String] as! CTFont
                    var dots = CGGlyph(0), unit: UniChar = 0x2026
                    CTFontGetGlyphsForCharacters(face, &unit, &dots, 1)
                    for (index, glyph) in zip(indices, glyphs) { result += glyph == dots ? "…" : (text as NSString).substring(with: NSRange(location: index, length: 1)) }
                }
                return result.filter { $0 != " " }
            }
            func letters(_ text: String) -> [UInt32] { text.unicodeScalars.map(\.value).sorted() }
            for width in stride(from: 24, to: Int(native.flowWidth), by: 1) {
                for (mode, type) in [(LoomTextTruncation.end, CTLineTruncationType.end), (.start, .start), (.middle, .middle)] {
                    let line = portable.lastLine(at: 0, count: 1, width: CGFloat(width), truncation: mode) {
                        LoomClusterText([.init("…", style: style)], shaper: shaper).breaker().rest(at: 0)
                    }.line
                    let left = shown(width, type), right = line.glyphs.reduce(into: "") { $0 += $1.isToken ? "…" : (text as NSString).substring(with: $1.range) }.filter { $0 != " " }
                    guard letters(left) == letters(right) else { continue }
                    compared += 1
                    XCTAssertTrue(right == left || right == shown(width + 4, type), "\(mode) \(width) \(right) \(left)")
                }
            }
        }
        XCTAssertGreaterThan(compared, 400)
    }
    #endif
}
