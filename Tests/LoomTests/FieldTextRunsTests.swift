@testable import LoomCore
import XCTest

final class FieldTextRunsTests: XCTestCase {
    private func texts(_ made: LoomFieldTextRuns, _ text: String) -> [String] {
        let bytes = Array(text.utf8)
        return made.runs.map { String(decoding: bytes[$0.bytes], as: UTF8.self) }
    }

    private func checkRoundTrip(_ made: LoomFieldTextRuns, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(texts(made, text).joined(), text, file: file, line: line)
        for run in made.runs {
            XCTAssertEqual(run.characters.reduce(0) { $0 + Int($1) }, run.bytes.count, file: file, line: line)
            XCTAssertLessThanOrEqual(run.characters.count, LoomFieldTextRuns.longestRun, file: file, line: line)
        }
        for index in text.indices + [text.endIndex] {
            let offset = index.utf16Offset(in: text)
            XCTAssertEqual(made.offset(of: made.position(of: offset))?.offset, offset, file: file, line: line)
        }
    }

    func testAnEmptyFieldHasOneEmptyRun() {
        let made = LoomFieldTextRuns("", lineStarts: [0])
        XCTAssertEqual(made.runs.map(\.characters), [[]])
        XCTAssertEqual(made.position(of: 0), .init(run: 0, character: 0))
        XCTAssertEqual(made.offset(of: .init(run: 0, character: 0))?.offset, 0)
    }

    func testCharactersAreWhatTheCaretStepsOver() {
        let text = "e\u{301}a 👨‍👩‍👧🇺🇦я"
        let made = LoomFieldTextRuns(text, lineStarts: [0])
        XCTAssertEqual(made.runs.map(\.characters), [[3, 1, 1, 18, 8, 2]])
        checkRoundTrip(made, text)
        XCTAssertEqual(made.position(of: 1), .init(run: 0, character: 0))
        XCTAssertEqual(made.position(of: 7), .init(run: 0, character: 3))
    }

    func testWordsBeginWhereTheCaretStopsGoingBackByWords() {
        let text = "  don't stop, v2.0 👍 я_1\nта же"
        let made = LoomFieldTextRuns(text, lineStarts: [0]), edit = LoomTextEdit(text, multiline: true)
        var stops: [Int] = [], at = edit.length
        while at > 0 {
            at = edit.word(from: at, forward: false)
            stops.insert(at, at: 0)
        }
        let starts = made.runs.indices.flatMap { run in made.runs[run].words.compactMap { made.offset(of: .init(run: run, character: Int($0)))?.offset } }
        XCTAssertEqual(starts, stops.filter { $0 > 0 })
        XCTAssertEqual(starts, [2, 8, 14, 19, 22, 26, 29])
    }

    func testABreakEndsItsRunAndTheCaretBeforeItStaysOnItsLine() {
        let text = "ab\n\ncd\r\n"
        let made = LoomFieldTextRuns(text, lineStarts: [0, 3, 4, 8])
        XCTAssertEqual(texts(made, text), ["ab\n", "\n", "cd\r\n", ""])
        XCTAssertEqual(made.runs.map(\.line), [0, 1, 2, 3])
        XCTAssertEqual(made.runs.map(\.characters), [[1, 1, 1], [1], [1, 1, 2], []])
        XCTAssertEqual(made.position(of: 2), .init(run: 0, character: 2))
        XCTAssertEqual(made.position(of: 3, line: 0), .init(run: 1, character: 0))
        XCTAssertEqual(made.position(of: 8), .init(run: 3, character: 0))
        checkRoundTrip(made, text)
    }

    func testABreakThatTheLayoutDoesNotShowStillEndsARun() {
        let made = LoomFieldTextRuns("ab\ncd\n", lineStarts: [0])
        XCTAssertEqual(texts(made, "ab\ncd\n"), ["ab\n", "cd\n", ""])
        XCTAssertEqual(made.runs.map(\.line), [0, 0, 0])
        XCTAssertFalse(made.runs.contains(where: \.joinsPrevious))
    }

    func testTheCaretAtAWrapStandsOnTheLineItWasPlacedOn() {
        let made = LoomFieldTextRuns("one two", lineStarts: [0, 4])
        XCTAssertEqual(made.position(of: 4), .init(run: 1, character: 0))
        XCTAssertEqual(made.position(of: 4, line: 1), .init(run: 1, character: 0))
        XCTAssertEqual(made.position(of: 4, line: 0), .init(run: 0, character: 4))
        XCTAssertEqual(made.offset(of: .init(run: 0, character: 4))?.line, 0)
        XCTAssertEqual(made.position(of: 2, line: 1), .init(run: 0, character: 2))
    }

    func testALongLineIsSplitIntoJoinedRuns() {
        let text = String(repeating: "word ", count: 120)
        let made = LoomFieldTextRuns(text, lineStarts: [0])
        XCTAssertEqual(made.runs.map(\.characters.count), [255, 255, 90])
        XCTAssertEqual(made.runs.map(\.joinsPrevious), [false, true, true])
        XCTAssertEqual(made.runs.map(\.words.count).reduce(0, +), 120)
        XCTAssertEqual(made.runs[1].words.first, 0)
        checkRoundTrip(made, text)
    }

    func testAWordCutByTheLimitDoesNotBeginAgain() {
        let made = LoomFieldTextRuns(String(repeating: "a", count: 300), lineStarts: [0])
        XCTAssertEqual(made.runs.map(\.words), [[0], []])
    }

    func testACharacterOver255BytesIsDividedBetweenItsScalars() {
        let text = "a" + String(repeating: "\u{301}", count: 200) + "b"
        XCTAssertEqual(text.count, 2)
        let made = LoomFieldTextRuns(text, lineStarts: [0])
        XCTAssertEqual(made.runs.map(\.characters), [[255, 146, 1]])
        XCTAssertEqual(made.runs.map(\.words), [[0]])
        checkRoundTrip(made, text)
    }

    func testARunHasOneDirectionAndTheBreakFollowsTheTextBeforeIt() {
        let text = "ab שלום 12\ncd"
        let bytes = Array(text.utf8)
        let made = LoomFieldTextRuns(text, lineStarts: [0, 15]) { _, range in bytes[range.lowerBound] == 0xD7 }
        XCTAssertEqual(texts(made, text), ["ab ", "שלום", " 12\n", "cd"])
        XCTAssertEqual(made.runs.map(\.isBackwards), [false, true, false, false])
        XCTAssertEqual(made.runs.map(\.joinsPrevious), [false, true, true, false])
        let hebrew = LoomFieldTextRuns("של\n", lineStarts: [0, 5]) { _, _ in true }
        XCTAssertEqual(hebrew.runs.map(\.isBackwards), [true, false])
        checkRoundTrip(made, text)
    }

    func testAPositionOfAnotherTextIsRefusedOrStaysInItsRun() {
        let made = LoomFieldTextRuns("ab", lineStarts: [0])
        XCTAssertNil(made.offset(of: .init(run: 1, character: 0)))
        XCTAssertNil(made.offset(of: .init(run: -1, character: 0)))
        XCTAssertEqual(made.offset(of: .init(run: 0, character: 9))?.offset, 2)
        XCTAssertEqual(made.offset(of: .init(run: 0, character: -9))?.offset, 0)
        XCTAssertEqual(made.position(of: 9), .init(run: 0, character: 2))
    }
}
