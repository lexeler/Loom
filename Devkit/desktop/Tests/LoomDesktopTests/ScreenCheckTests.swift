#if LOOM_CAPTURE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomDesktop
@testable import LoomRenderer
import XCTest

final class ScreenCheckTests: XCTestCase {
    private func file(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("CheckScreens/\(name).loom")
    }

    private func check(_ name: String) throws -> CheckReport {
        try ScreenCheck.run(file(name), options: Options([file(name).path, "--check"]))
    }

    private func lines(_ name: String) throws -> [Int] {
        try check(name).findings.map(\.line).sorted()
    }

    func testOneBlankListRowFrameIsReportedOnce() throws {
        let report = try check("flash")
        let findings = report.findings.filter { $0.data == "mock" }
        XCTAssertEqual(findings.map(\.kind), ["flashes"])
        XCTAssertEqual(findings.map(\.line), [6])
        XCTAssertTrue(try check("flash-fixed").findings.isEmpty)
    }

    func testRowsThatGrowLaterAreReported() throws {
        XCTAssertEqual(try lines("grows"), [8, 9])
        XCTAssertEqual(try lines("grows-fixed"), [])
    }

    func testAnArrivingPictureThatMovesRowsIsReported() throws {
        XCTAssertEqual(try lines("photos"), [7, 8])
        XCTAssertEqual(try lines("photos-fixed"), [])
    }

    func testAnAvatarThatJumpsWhileScrollingIsReported() throws {
        XCTAssertEqual(try lines("avatars"), [8])
        XCTAssertEqual(try lines("avatars-fixed"), [])
    }

    func testInsertedRevealedAndReorderedRowsAreNotReported() throws {
        XCTAssertEqual(try lines("meant"), [])
    }

    func testDrawingWithoutAChangeOfThePictureIsReported() throws {
        func text(_ name: String) throws -> String {
            try ScreenCheck.run(file(name), options: Options([file(name).path, "--check", "--data", "mock", "--steps", "open"])).text
        }
        XCTAssertEqual(try text("needless"), "needless.loom:4: needless-drawing: asks for a new frame 15 times in a row although the picture stays the same (vstack/rect, data mock, step open, frame 16)")
        XCTAssertEqual(try text("needless-fixed"), "")
        XCTAssertEqual(try text("ticks"), "ticks.loom:4: needless-drawing: changes 15 times in a row although the picture stays the same (vstack/rect, data mock, step open, frame 16)")
        XCTAssertEqual(try text("ticks-fixed"), "")
        XCTAssertEqual(try text("lively"), "")
    }

    func testALoopThatBuildsEveryRowIsGivenFewerRowsBeforeItOpens() throws {
        let file = file("nested")
        let report = try ScreenCheck.run(file, options: Options([file.path, "--check", "--data", "many"]))
        XCTAssertEqual(report.runs.map(\.rows), [200])
        XCTAssertEqual(report.findings.map(\.line), [])
        XCTAssertLessThan(report.runs[0].seconds, 10)
    }

    func testARunReportsItsDataStepsAndTheSameFindingsTwice() throws {
        let first = try check("photos"), second = try check("photos")
        XCTAssertEqual(first.runs.map(\.data), ["mock", "none", "one", "many"])
        XCTAssertEqual(first.runs.map(\.rows), [4, 0, 1, 20_000])
        XCTAssertEqual(first.runs[0].steps, ["open", "scroll", "resize", "close"])
        XCTAssertEqual(first.findings.map(\.frame), second.findings.map(\.frame))
        XCTAssertEqual(first.text, second.text)
    }

    func testGeneratedRowsHaveTheirOwnIdsAndAreTheSameEveryTime() throws {
        let document = try LoomCompiler.compile("state rows = [[\"id\": 1, \"title\": \"A long title\"]]\nText(\"x\")")
        let made = CheckData.state("many", document: document, mock: [:])
        XCTAssertEqual(made.state, CheckData.state("many", document: document, mock: [:]).state)
        guard case let .list(rows)? = made.state["rows"] else { return XCTFail("no rows") }
        let ids = rows.compactMap { row -> Value? in
            guard case let .record(fields) = row else { return nil }
            return fields["id"]
        }
        XCTAssertEqual(ids.count, 20_000)
        XCTAssertEqual(Set(ids.map(\.text)).count, 20_000)
    }

    func testUnknownNamesAndOptionsOfAWindowAreRefused() throws {
        XCTAssertThrowsError(try Options(["a.loom", "--data", "none"]))
        XCTAssertThrowsError(try Options(["a.loom", "--check", "--shot", "a.png"]))
        for option in [["--data", "some"], ["--steps", "jump"], ["--find", "unknown-kind"]] {
            let options = try Options([file("grows").path, "--check"] + option)
            XCTAssertThrowsError(try ScreenCheck.run(file("grows"), options: options))
        }
    }
}
#endif
