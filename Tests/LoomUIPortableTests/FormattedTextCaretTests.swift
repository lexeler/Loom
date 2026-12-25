#if LOOM_PORTABLE
import Foundation
import LoomCore
@testable import LoomUI
import XCTest

/// A caret, a click and a selection in one long paragraph of `LoomFormattedText`: what they look up, and that the direction of a line is the one
/// that its paragraph was typeset with.
final class FormattedTextCaretTests: XCTestCase {
    private struct Random {
        var state: UInt64
        mutating func next(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
    }

    private func fields(_ size: CGFloat) -> [NSAttributedString.Key: Any] { [.font: LoomFont.systemFont(ofSize: size), .foregroundColor: LoomColor.black] }

    private func text(_ random: inout Random, pieces: Int) -> NSAttributedString {
        let words = ["alpha", "be", "gamma", "wrapping", "a", "123", "hello,", "x"], arabic = ["مرحبا", "بالعالم", "كلمة", "نص"], hebrew = ["שלום", "עולם"]
        let breaks = ["\n", "\n\n", "\r\n", "\u{2029}", "\n"], marks = ["😀", "e\u{301}", "\t", "(", "!"]
        let result = NSMutableAttributedString()
        for _ in 0..<pieces {
            let size: CGFloat = random.next(4) == 0 ? 22 : 15
            switch random.next(12) {
            case 0: result.append(NSAttributedString(string: breaks[random.next(breaks.count)], attributes: fields(size)))
            case 1, 2: result.append(NSAttributedString(string: arabic[random.next(arabic.count)] + " ", attributes: fields(size)))
            case 3: result.append(NSAttributedString(string: hebrew[random.next(hebrew.count)] + " ", attributes: fields(size)))
            case 4: result.append(NSAttributedString(string: marks[random.next(marks.count)], attributes: fields(size)))
            default: result.append(NSAttributedString(string: words[random.next(words.count)] + " ", attributes: fields(size)))
            }
        }
        return result
    }

    private func lines(_ flow: LoomFormattedText) -> [LoomFormattedText.Line] {
        var found: [LoomFormattedText.Line] = []
        flow.visitLines { found.append($0); return true }
        return found
    }

    func testTheDirectionOfALineIsTheOneOfItsParagraph() {
        var random = Random(state: 7)
        var checked = 0, rightToLeftParagraphs = 0, leftToRightWithRightToLeftWords = 0
        for round in 0..<60 {
            let attributed = text(&random, pieces: 1 + random.next(round < 40 ? 60 : 200))
            let flow = LoomFormattedText(attributed, width: CGFloat(40 + random.next(300)))
            for line in lines(flow) where line.range.length > 0 {
                let visible = line.range, frame = TextEditorLine(range: visible, rect: line.frame, used: line.frame)
                guard let bidi = flow.layout.bidiLine(visible, in: frame) else { continue }
                let paragraphIsRightToLeft = flow.layout.isRightToLeft(at: visible.location)
                XCTAssertEqual(bidi.rightToLeftBase, paragraphIsRightToLeft, "round \(round) line at \(visible.location)")
                checked += 1
                if paragraphIsRightToLeft { rightToLeftParagraphs += 1 } else { leftToRightWithRightToLeftWords += 1 }
            }
        }
        XCTAssertGreaterThan(checked, 500)
        XCTAssertGreaterThan(rightToLeftParagraphs, 100)
        XCTAssertGreaterThan(leftToRightWithRightToLeftWords, 100)
    }

    private func paragraph(_ count: Int, arabic: Bool) -> LoomFormattedText {
        var random = Random(state: UInt64(count))
        var string = ""
        while string.utf16.count < count {
            string += arabic ? ["مرحبا", "بالعالم", "كلمة", "نص"][random.next(4)] + " " : ["alpha", "be", "gamma", "wrapping", "x"][random.next(5)] + " "
        }
        return LoomFormattedText(NSAttributedString(string: String(string.prefix(count)), attributes: fields(15)), width: 300)
    }

    func testACaretAClickAndAWalkInOneLongParagraphDoNotSearchItAgain() {
        for arabic in [false, true] {
            for count in [3_000, 12_000] {
                let flow = paragraph(count, arabic: arabic), middle = CGPoint(x: 100, y: flow.height / 2)
                XCTAssertGreaterThan(flow.height, 0)
                let before = flow.layout.searched
                XCTAssertGreaterThan(before, 0, "the typesetting reads the paragraph")
                let walked = lines(flow).count
                _ = flow.index(at: middle)
                for index in [0, count / 3, count / 2, count - 1, count] { XCTAssertEqual(flow.segments(of: NSRange(location: index, length: 0)).count, 1) }
                XCTAssertEqual(flow.segments(of: NSRange(location: 0, length: count)).isEmpty, false)
                XCTAssertGreaterThan(walked, count / 120)
                XCTAssertEqual(flow.layout.searched, before, "\(count) characters, arabic \(arabic): something searched the paragraph again")
            }
        }
    }

    func testTheCountOfSearchesSeesTheSearchOfTheDirection() {
        let flow = paragraph(3_000, arabic: true)
        XCTAssertGreaterThan(flow.height, 0)
        let before = flow.layout.searched
        _ = flow.layout.isRightToLeft(at: 1_500)
        XCTAssertGreaterThanOrEqual(flow.layout.searched - before, 3_000)
    }
}
#endif
