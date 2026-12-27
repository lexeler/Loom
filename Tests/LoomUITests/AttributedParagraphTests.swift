import AppKit
import CoreText
import XCTest
@testable import LoomUI

final class AttributedParagraphTests: XCTestCase {
    private typealias Block = TextSystem.AttributedParagraphBlock
    private typealias Options = TextSystem.AttributedParagraphOptions
    private typealias Paragraph = TextSystem.AttributedParagraph
    private typealias Shape = TextSystem.AttributedParagraphShape

    private func text(_ string: String, color: NSColor = .black) -> NSMutableAttributedString {
        NSMutableAttributedString(string: string, attributes: [.font: NSFont(name: "Helvetica", size: 13)!, .foregroundColor: color])
    }

    private func options(_ change: (inout Options) -> Void = { _ in }) -> Options {
        var options = Options()
        options.rules = .textView
        change(&options)
        return options
    }

    private func block(_ location: Int, _ length: Int, header: CGSize = .zero, id: Int = 0) -> Block {
        Block(range: NSRange(location: location, length: length), padding: 4, trailingInset: 20, headerSize: header, id: id)
    }

    private func tokenColor(_ line: CTLine) -> CGColor? {
        (CTLineGetGlyphRuns(line) as! [CTRun]).last.flatMap { LoomCoreTextBackend.ink(CTRunGetAttributes($0) as NSDictionary) } as! CGColor?
    }

    func testExistingEntryPointKeepsAdjacentQuotesOfStarsTransactions() {
        let content = text("Gift for you\nlet a = 1\nquoted words follow here\nThank you")
        let shape = TextSystem.shapeAttributedParagraph(content, width: 120, blocks: [
            block(13, 10, header: CGSize(width: 40, height: 20)), block(23, 25),
        ])
        XCTAssertEqual(shape.size, CGSize(width: 107, height: 101))
        XCTAssertEqual(shape.lines.map(\.range.length), [13, 10, 13, 12, 9])
        XCTAssertEqual(shape.lines.map(\.frame), [
            CGRect(x: 0, y: 12, width: 64, height: 13), CGRect(x: 8, y: 51, width: 47, height: 13), CGRect(x: 8, y: 65, width: 79, height: 13),
            CGRect(x: 8, y: 79, width: 63, height: 13), CGRect(x: 0, y: 99, width: 61, height: 13),
        ])
        XCTAssertEqual(shape.blocks.map(\.frame), [CGRect(x: 0, y: 18, width: 107, height: 69)])
        XCTAssertEqual(shape.blocks.map(\.firstLine), [NSRange(location: 13, length: 10)])
    }

    func testExistingEntryPointKeepsLimitedQuotesOfTranslate() {
        let content = text("Translate this quoted text that is far too long for two lines of it")
        let shape = TextSystem.shapeAttributedParagraph(content, width: 150, lineLimit: 2, blocks: [block(15, 11)])
        XCTAssertTrue(shape.truncated)
        XCTAssertEqual(shape.size, CGSize(width: 146, height: 28))
        XCTAssertEqual(shape.lines.map(\.range), [NSRange(location: 0, length: 27), NSRange(location: 27, length: 40)])
        XCTAssertEqual(shape.lines.map(\.frame), [CGRect(x: 0, y: 12, width: 146, height: 13), CGRect(x: 0, y: 26, width: 143, height: 13)])
        XCTAssertEqual(shape.blocks.map(\.frame), [CGRect(x: 0, y: -1, width: 174, height: 21)])
        XCTAssertNotNil(tokenColor(shape.lines[1].line))
    }

    func testExistingEntryPointIgnoresInfiniteWidthAndQuotesOpenedByTheLastLine() {
        XCTAssertTrue(TextSystem.shapeAttributedParagraph(text("plain quote"), width: .infinity).lines.isEmpty)
        let shape = TextSystem.shapeAttributedParagraph(text("plain quote"), width: 150, blocks: [block(6, 5)])
        XCTAssertEqual(shape.size, CGSize(width: 64, height: 14))
        let matched = Paragraph(text("plain quote"), blocks: [block(6, 5)]).shape(width: 150, options: options())
        XCTAssertEqual(matched.size, CGSize(width: 64, height: 19))
    }

    func testAdjacentBlocksWithDifferentIdentifiersGetTheirOwnSpacingAndFrame() {
        let content = text("one\ntwo\nthree")
        func shape(_ ids: [Int]) -> Shape { Paragraph(content, blocks: [block(0, 4, id: ids[0]), block(4, 4, id: ids[1])]).shape(width: 200, options: options()) }
        let joined = shape([1, 1])
        let separate = shape([1, 2])
        XCTAssertEqual(joined.blocks.count, 1)
        XCTAssertEqual(separate.blocks.map(\.index), [0, 1])
        XCTAssertEqual(separate.lines[1].frame.minY - joined.lines[1].frame.minY, 11)
        XCTAssertEqual(Set(separate.blocks.map(\.frame.width)).count, 1)
        XCTAssertEqual(separate.lines.map(\.startsInBlock), [true, true, false])
        let touching = Paragraph(content, blocks: [block(0, 4, id: 1), block(4, 4, id: 2)]).shape(width: 200, options: options { $0.lineSpacing = -3 })
        XCTAssertTrue(touching.blocks.count == 2 && touching.blocks[0].frame.intersects(touching.blocks[1].frame))
    }

    func testLastLimitedLineHasNoBlock() {
        let content = text("quoted words that need more than a single line")
        let shape = Paragraph(content, blocks: [block(0, content.length)]).shape(width: 100, options: options { $0.lineLimit = 1 })
        XCTAssertTrue(shape.blocks.isEmpty)
        XCTAssertEqual(shape.lines[0].frame.minX, 8)
    }

    func testTrailingCutoutNarrowsLinesAndShiftsRightToLeftGlyphs() {
        let cutout = CGSize(width: 60, height: 30)
        let options = options { $0.cutouts = .init(topTrailing: cutout) }
        let latin = Paragraph(text("several words that wrap beside a small picture and continue under it at the full width")).shape(width: 160, options: options)
        XCTAssertEqual(latin.lines[0].frame.minX, 0)
        XCTAssertLessThanOrEqual(latin.lines[0].frame.width, 100)
        XCTAssertGreaterThan(latin.lines[2].frame.width, 100)
        let hebrew = Paragraph(text("שלום")).shape(width: 160, options: options)
        let pen = CGFloat(CTLineGetPenOffsetForFlush(hebrew.lines[0].line, 1, Double(hebrew.size.width)))
        XCTAssertEqual(hebrew.glyphOrigins()[0].x, pen - cutout.width)
    }

    func testTruncationTypesAndColor() {
        let content = text("beginning of a sentence and its ending", color: .red)
        func line(_ change: (inout Options) -> Void) -> Shape.Line {
            Paragraph(content).shape(width: 90, options: options { $0.lineLimit = 1; change(&$0) }).lines[0]
        }
        XCTAssertEqual(tokenColor(line { _ in }.line), .red)
        XCTAssertEqual(tokenColor(line { $0.truncationColor = .green }.line), .green)
        let start = line { $0.truncation = .start }
        XCTAssertEqual(CTLineGetStringIndexForPosition(start.line, CGPoint(x: start.frame.width - 1, y: 0)), content.length)
    }

    func testExactWidthTakesTheTruncationPath() {
        let content = text("exact")
        let line = CTLineCreateWithAttributedString(content)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        XCTAssertTrue(Paragraph(content).shape(width: width, options: options { $0.lineLimit = 1 }).truncated)
        XCTAssertFalse(Paragraph(content).shape(width: width.nextUp, options: options { $0.lineLimit = 1 }).truncated)
    }

    func testALineBreakCutsTheLastLineOnlyWhenTextFollows() {
        for (string, truncated) in [("a\nb\n", false), ("a\r\nb\r\n", false), ("a\n\nb", true), ("a\nb\n\n", true)] {
            XCTAssertEqual(Paragraph(text(string)).shape(width: 200, options: options { $0.lineLimit = 2 }).truncated, truncated, string)
        }
        XCTAssertFalse(Paragraph(text("a\nb\nc")).shape(width: 200, options: options { $0.lineLimit = 2; $0.truncation = .middle }).truncated)
    }

    func testDirectionUsesTheFirstRunExceptOnTheLastAllowedLine() {
        let content = text("abc שלום")
        XCTAssertEqual(Paragraph(content).shape(width: 200, options: options()).lines[0].flush, 0)
        XCTAssertEqual(Paragraph(content).shape(width: 200, options: options { $0.lineLimit = 1 }).lines[0].flush, 1)
        XCTAssertEqual(Paragraph(text("שלום")).shape(width: 200, options: options { $0.penFlush = 1 }).lines[0].flush, 0)
        XCTAssertEqual(Paragraph(text("שלום")).shape(width: 200, options: options { $0.penFlush = 0.5 }).lines[0].flush, 0.5)
    }

    func testRightToLeftGlyphsInABlockMoveBeforeTheTrailingInset() {
        let shape = Paragraph(text("שלום"), blocks: [block(0, 4)]).shape(width: 200, options: options())
        let pen = CGFloat(CTLineGetPenOffsetForFlush(shape.lines[0].line, 1, Double(shape.size.width)))
        XCTAssertEqual(shape.glyphOrigins()[0].x, pen + 8 - 28)
    }

    func testBaselineOffsetLineSpacingAndDrawingSize() {
        let shape = Paragraph(text("one\ntwo")).shape(width: 200, options: options {
            $0.lineSpacing = 3.5
            $0.baselineOffset = 2
            $0.glyphOffset = -4
        })
        XCTAssertEqual(shape.lines.map(\.frame.minY), [9, 25.5])
        XCTAssertEqual(shape.size.height, 33)
        XCTAssertEqual(shape.glyphOrigins(drawingSize: CGSize(width: shape.size.width, height: 43)).map(\.y), [10, 26.5])
    }

    func testDecorationsFollowAttributeRunsAndHostRanges() {
        let content = text("plain struck under ZZ")
        content.addAttribute(.strikethroughStyle, value: 1, range: NSRange(location: 6, length: 6))
        let embedded = NSRange(location: 19, length: 2)
        func paragraph(undecorated: [NSRange] = []) -> Paragraph {
            Paragraph(content, embeddedRanges: [embedded], underlineRanges: [NSRange(location: 6, length: 6)], undecoratedRanges: undecorated)
        }
        let shape = paragraph().shape(width: 400, options: options())
        XCTAssertEqual(shape.decorations.map(\.kind), [.strikethrough, .underline])
        XCTAssertEqual(shape.decorations[0].frame.height, CTFontGetCapHeight(NSFont(name: "Helvetica", size: 13)!))
        XCTAssertEqual(shape.decorations[0].frame.minX, shape.decorations[1].frame.minX)
        XCTAssertEqual(shape.decorations[0].frame.minX, floor(CTLineGetOffsetForStringIndex(shape.lines[0].line, 6, nil)))
        XCTAssertEqual(shape.decorations[0].frame.maxX, ceil(CTLineGetOffsetForStringIndex(shape.lines[0].line, 12, nil)))
        let start = CTLineGetOffsetForStringIndex(shape.lines[0].line, embedded.location, nil)
        XCTAssertEqual(shape.embeddedItems.map(\.range), [embedded])
        XCTAssertEqual(shape.embeddedItems[0].rect.minX, floor(start) - 1)
        XCTAssertEqual(shape.embeddedItems[0].rect.width.truncatingRemainder(dividingBy: 2), 0)
        XCTAssertTrue(paragraph(undecorated: [NSRange(location: 6, length: 6)]).shape(width: 400, options: options()).decorations.isEmpty)
        XCTAssertEqual(TextSystem.shapeAttributedParagraph(content, width: 400).decorations.count, 0)
    }

    func testRangeRectsCoverEachLine() {
        let shape = Paragraph(text("first words\nsecond words")).shape(width: 200, options: options())
        let rects = shape.textRects(for: NSRange(location: 6, length: 12))
        XCTAssertEqual(rects.map(\.line), [0, 1])
        XCTAssertEqual(rects[1].rect.minX, 0)
        XCTAssertEqual(rects[1].rect.minY, shape.lines[1].frame.minY - 13 + 2)
        XCTAssertEqual(shape.coverRects(for: NSRange(location: 6, length: 12)).map(\.rect), rects.map(\.rect))
    }

    func testWrappedLinesMeasureTabsFromTheOldOffset() {
        let content = text("a\tb")
        func width(offset: Double) -> CGFloat {
            let line = CTTypesetterCreateLineWithOffset(CTTypesetterCreateWithAttributedString(content), CFRange(location: 0, length: 3), offset)
            return ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        }
        XCTAssertNotEqual(width(offset: 100), width(offset: 0))
        XCTAssertEqual(Paragraph(content).shape(width: 300, options: options()).lines[0].frame.width, width(offset: 100))
        XCTAssertEqual(Paragraph(content).shape(width: 300, options: options { $0.lineLimit = 1 }).lines[0].frame.width, width(offset: 0))
    }

    func testRightToLeftLastLineLeavesInsetsOutOfTheWidth() {
        let cutout = CGSize(width: 60, height: 30)
        func extra(_ string: String, limit: Int?, blocks: [Block] = [], cutouts: Options.Cutouts = .init()) -> CGFloat {
            let shape = Paragraph(text(string), blocks: blocks).shape(width: 300, options: options { $0.lineLimit = limit; $0.cutouts = cutouts })
            return shape.size.width - shape.lines[0].frame.width
        }
        for cutouts in [Options.Cutouts(topLeading: cutout), Options.Cutouts(topTrailing: cutout)] {
            XCTAssertEqual(extra("word", limit: nil, cutouts: cutouts), 60)
            XCTAssertEqual(extra("word", limit: 1, cutouts: cutouts), 60)
            XCTAssertEqual(extra("שלום", limit: nil, cutouts: cutouts), 60)
            XCTAssertEqual(extra("שלום", limit: 1, cutouts: cutouts), 0)
        }
        XCTAssertEqual(extra("שלום", limit: nil, blocks: [block(0, 4)]), 28)
        XCTAssertEqual(extra(String(repeating: "שלום ", count: 3), limit: 1, blocks: [block(0, 15)]), 0)
    }

    func testCutoutReplacesTheBlockInsetAndReservesOnlyItsBand() {
        let content = text("quoted words that wrap beside a picture and then continue below it for a while")
        let shape = Paragraph(content, blocks: [block(0, content.length)]).shape(width: 200, options: options { $0.cutouts = .init(topLeading: CGSize(width: 60, height: 31)) })
        XCTAssertEqual(shape.lines.map(\.frame.minX), [60, 60, 8, 8])
        XCTAssertEqual(shape.lines.map(\.range.length), [18, 14, 26, 20])
        XCTAssertEqual(shape.blocks.count, 1)
        XCTAssertEqual(shape.blocks[0].frame.width, shape.lines.map { $0.frame.width + ($0.frame.minX == 60 ? 60 : 28) }.max())
    }

    func testBottomCutoutReservesOnlyTheTruncatedLine() {
        let content = text("several words that need more room than one line has")
        func width(_ reserve: CGFloat) -> CGFloat {
            Paragraph(content).shape(width: 150, options: options { $0.lineLimit = 1; $0.cutouts = .init(bottomTrailing: CGSize(width: reserve, height: 9)) }).lines[0].frame.width
        }
        XCTAssertGreaterThan(width(0), 110)
        XCTAssertLessThanOrEqual(width(40), 110)
        XCTAssertGreaterThan(width(40), 80)
    }

    func testEllipsisTakesTheNearestVisibleColorBeforeTheCut() {
        let content = text("red words then hidden words and blue ones")
        content.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 10))
        content.addAttribute(.foregroundColor, value: NSColor.clear, range: NSRange(location: 10, length: 18))
        content.addAttribute(.foregroundColor, value: NSColor.blue, range: NSRange(location: 28, length: content.length - 28))
        func color(_ content: NSAttributedString, width: CGFloat, embedded: [NSRange] = []) -> CGColor? {
            let shape = Paragraph(content, embeddedRanges: embedded).shape(width: width, options: options { $0.lineLimit = 1 })
            XCTAssertTrue(shape.truncated)
            return tokenColor(shape.lines[0].line)
        }
        XCTAssertEqual(color(content, width: 40), .red)
        XCTAssertEqual(color(content, width: 110), .red)
        XCTAssertEqual(color(content, width: 220), .blue)
        XCTAssertEqual(color(content.attributedSubstring(from: NSRange(location: 10, length: content.length - 10)), width: 40), .blue)
        XCTAssertEqual(color(content, width: 220, embedded: [NSRange(location: 10, length: content.length - 10)]), .red)
    }

    func testLinesAfterABlockKeepItsBreakInset() {
        let content = text("quote\nplain words that wrap after the quote has ended")
        func lengths(width: CGFloat, blocks: [Block]) -> [Int] {
            Paragraph(content, blocks: blocks).shape(width: width, options: options()).lines.dropFirst().map(\.range.length)
        }
        XCTAssertEqual(lengths(width: 168, blocks: [block(0, 6)]), lengths(width: 140, blocks: []))
        XCTAssertNotEqual(lengths(width: 168, blocks: []), lengths(width: 140, blocks: []))
    }

    func testBlockHeightsAndHeaders() {
        let content = text("intro\nquote\nafter")
        let shape = Paragraph(content, blocks: [block(6, 6, header: CGSize(width: 70, height: 20))]).shape(width: 200, options: options())
        XCTAssertEqual(shape.lines.map(\.frame.minY), [12, 51, 71])
        XCTAssertEqual(shape.size, CGSize(width: 98, height: 73))
        XCTAssertEqual(shape.blocks.map(\.frame), [CGRect(x: 0, y: 18, width: 98, height: 41)])
        XCTAssertEqual(Paragraph(text("a\nb")).shape(width: 200, options: options()).size.height, 28)
        let limited = Paragraph(text("a\nb")).shape(width: 200, options: options { $0.lineLimit = 2; $0.fillsWidth = true })
        XCTAssertEqual(limited.size, CGSize(width: 200, height: 28))
    }

    func testEmbeddedItemsOfTwoHundredPointsOrMoreAreLeftOut() throws {
        let content = text(String(repeating: "m", count: 40))
        func item(_ length: Int) -> CGRect? {
            Paragraph(content, embeddedRanges: [NSRange(location: 0, length: length)]).shape(width: 1000, options: options()).embeddedItems.first?.rect
        }
        let fitting = try XCTUnwrap(item(18))
        XCTAssertEqual(fitting.width, 200)
        XCTAssertNil(item(19))
        let dashes = NSAttributedString(string: String(repeating: "—", count: 20), attributes: [.font: NSFont(name: "Helvetica", size: 10)!])
        XCTAssertTrue(Paragraph(dashes, embeddedRanges: [NSRange(location: 0, length: 20)]).shape(width: 1000, options: options()).embeddedItems.isEmpty)
        XCTAssertEqual(Paragraph(dashes, embeddedRanges: [NSRange(location: 0, length: 19)]).shape(width: 1000, options: options()).embeddedItems.first?.rect.width, 194)
    }

    func testEmbeddedItemsFollowTheirGlyphsAndThePen() throws {
        let content = text("ab mm\nlonger second line")
        let range = NSRange(location: 3, length: 2)
        func rect(_ change: (inout Options) -> Void = { _ in }) throws -> CGRect {
            try XCTUnwrap(Paragraph(content, embeddedRanges: [range]).shape(width: 300, options: options(change)).embeddedItems.first?.rect)
        }
        let line = CTLineCreateWithAttributedString(content.attributedSubstring(from: NSRange(location: 0, length: 5)))
        let left = floor(CTLineGetOffsetForStringIndex(line, 3, nil))
        let width = ceil(CTLineGetOffsetForStringIndex(line, 5, nil)) - left
        let plain = try rect()
        XCTAssertEqual(plain.minX, left - 1)
        XCTAssertEqual(plain.width, width + width.truncatingRemainder(dividingBy: 2) + 4)
        XCTAssertEqual(plain.minY, 12 - 11 - 2)
        XCTAssertGreaterThan(try rect { $0.penFlush = 1 }.minX, plain.minX + 50)
        XCTAssertEqual(try rect { $0.penFlush = 0.5 }.minX.truncatingRemainder(dividingBy: 1), 0)
        XCTAssertEqual(try rect { $0.baselineOffset = 0.3 }.minY, plain.minY + 0.3, accuracy: 0.001)
        XCTAssertEqual(try rect { $0.baselineOffset = 0.3; $0.embeddedPixelScale = 2 }.minY, plain.minY)
    }

    func testRemovedCharactersDoNotLeaveRulesOrItems() {
        let content = text("short start and a very long remainder that is cut")
        content.addAttribute(.underlineStyle, value: 1, range: NSRange(location: 6, length: 30))
        content.addAttribute(.strikethroughStyle, value: 1, range: NSRange(location: 40, length: 5))
        let item = NSRange(location: 46, length: 2)
        let shape = Paragraph(content, embeddedRanges: [item], undecoratedRanges: [NSRange(location: 0, length: content.length)])
            .shape(width: 120, options: options { $0.lineLimit = 1 })
        XCTAssertEqual(shape.decorations.map(\.kind), [.underline])
        XCTAssertEqual(shape.decorations.first?.frame.maxX, shape.lines[0].frame.width)
        XCTAssertTrue(shape.embeddedItems.isEmpty)
    }

    func testContextColoredLineStartHidesRulesOfATruncatedLine() {
        let content = text("underlined words that are cut somewhere")
        content.addAttribute(.underlineStyle, value: 1, range: NSRange(location: 0, length: content.length))
        let options = options { $0.lineLimit = 1 }
        XCTAssertEqual(Paragraph(content).shape(width: 100, options: options).decorations.count, 1)
        content.addAttribute(.init(kCTForegroundColorFromContextAttributeName as String), value: true, range: NSRange(location: 0, length: content.length))
        XCTAssertTrue(Paragraph(content).shape(width: 100, options: options).decorations.isEmpty)
    }

    func testCoverRectsFollowRightToLeftLines() {
        let shape = Paragraph(text("שלום\na longer line")).shape(width: 300, options: options())
        let range = NSRange(location: 0, length: 4)
        XCTAssertEqual(shape.coverRects(for: range)[0].rect.maxX, shape.size.width, accuracy: 1)
        XCTAssertLessThan(shape.textRects(for: range)[0].rect.maxX, 60)
    }

    func testTruncationThatDoesNotFitKeepsAValidSourceRange() {
        let sources = ["ab", "שא", "🤡", "first\nab"]
        for source in sources {
            let content = text(source)
            let all = NSRange(location: 0, length: content.length)
            content.addAttributes([.underlineStyle: 1, .strikethroughStyle: 1], range: all)
            let paragraph = Paragraph(content, blocks: [block(0, all.length)], embeddedRanges: [NSRange(location: 0, length: 2)])
            for limit in [1, 2] {
                for truncation in [CTLineTruncationType.start, .middle, .end] {
                    let shape = paragraph.shape(width: 1, options: options {
                        $0.lineLimit = limit
                        $0.truncation = truncation
                    })
                    XCTAssertTrue(shape.lines.allSatisfy { $0.range.location >= 0 && NSMaxRange($0.range) <= all.length }, source)
                    XCTAssertTrue(shape.decorations.allSatisfy { NSMaxRange($0.range) <= all.length })
                }
            }
        }
    }

    func testShapingDoesNotDependOnEarlierWidths() {
        for string in ["Wi👨‍👩‍👧‍👦\u{200B} wrapping ", "\u{AD}   🇺🇦 👨‍👩‍👧‍👦", "a 👨‍👩‍👧‍👦 e\u{301}\u{302} שלום 123"] {
            let content = text(string)
            content.addAttribute(.strikethroughStyle, value: 1, range: NSRange(location: 0, length: content.length / 2))
            content.addAttribute(.underlineStyle, value: 1, range: NSRange(location: 1, length: 3))
            let reused = Paragraph(content)
            for limit in [1, 2, 3] {
                for width: CGFloat in [180, 90, 33, 411, 33] {
                    let options = options { $0.lineLimit = limit }
                    func carets(_ shape: Shape) -> [CGFloat] {
                        shape.decorations.map(\.frame.minX) + shape.decorations.map(\.frame.width)
                            + (0 ..< content.length).flatMap { shape.textRects(for: NSRange(location: $0, length: 1)).map(\.rect.minX) }
                    }
                    XCTAssertEqual(carets(reused.shape(width: width, options: options)), carets(Paragraph(content).shape(width: width, options: options)))
                }
            }
        }
    }

    func testPreparedParagraphMatchesFreshShapingAcrossWidthsAndQueues() {
        let content = text("one two three four five שלום six seven\neight nine ten eleven twelve thirteen fourteen")
        content.addAttribute(.strikethroughStyle, value: 1, range: NSRange(location: 4, length: 30))
        func summary(_ shape: Shape) -> [CGRect] { [CGRect(origin: .zero, size: shape.size)] + shape.lines.map(\.frame) + shape.decorations.map(\.frame) }
        let widths: [CGFloat] = [300, 120, 77, 40, 300]
        let expected = widths.map { summary(Paragraph(content).shape(width: $0, options: options())) }
        let prepared = Paragraph(content)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            XCTAssertEqual(widths.map { summary(prepared.shape(width: $0, options: options())) }, expected)
        }
    }

    func testTextWithoutVisibleGlyphsStillHasALayout() throws {
        for string in ["\u{3164}", "\u{200B}", "\u{200B}\u{200B}"] {
            let content = text(string)
            let shape = Paragraph(content).shape(width: 200, options: options())
            XCTAssertEqual(shape.lines.count, 1)
            XCTAssertEqual(shape.size, CGSize(width: 0, height: 14))
            XCTAssertEqual(shape.coverRects(for: NSRange(location: 0, length: content.length)).count, 1)
            let host = try XCTUnwrap(LoomHostTextLayout(lines: shape.lines.map(\.line), origins: shape.glyphOrigins(), size: shape.size,
                                                        lineHeight: shape.lineHeight, string: content, paletteIdentity: 0, supported: true))
            XCTAssertEqual(host.lines.count, 1)
        }
    }

    func testEmptyTextHasNoLines() {
        XCTAssertTrue(Paragraph(text("")).shape(width: 200, options: options()).lines.isEmpty)
        XCTAssertEqual(Paragraph(text("")).shape(width: 200, options: options { $0.fillsWidth = true }).size, CGSize(width: 200, height: 0))
    }
}
