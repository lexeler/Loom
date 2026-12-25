import XCTest
@testable import LoomUI

final class OverrideMergeTests: XCTestCase {
    func testUnifiedDiffAndReverseRoundTrip() throws {
        let old = "a\nb\nc\nd\n"
        let new = "a\nB\nc\nd\ne\n"
        let diff = try XCTUnwrap(LoomTextMerge.unifiedDiff(from: old, to: new, name: "screen.loom"))
        XCTAssertEqual(LoomTextMerge.reverse(diff, appliedTo: new), old)
    }

    func testThreeWayMergeCombinesDisjointEditsAndReportsConflict() {
        let base = "1\n2\n3\n4\n5\n"
        let ours = "one\n2\n3\n4\n5\n"
        let theirs = "1\n2\n3\n4\nfive\n"
        XCTAssertEqual(LoomTextMerge.merge(base: base, ours: ours, theirs: theirs), .merged("one\n2\n3\n4\nfive\n"))

        let conflict = LoomTextMerge.merge(base: base, ours: "1\nX\n3\n4\n5\n", theirs: "1\nY\n3\n4\n5\n")
        if case .conflict = conflict {
        } else {
            XCTFail("expected conflict, got \(conflict)")
        }
    }

    private func windows(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: "\r\n")
    }

    private func assertMerge(_ base: String, _ ours: String, _ theirs: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .merged(merged) = LoomTextMerge.merge(base: base, ours: ours, theirs: theirs) else {
            return XCTFail("not merged", file: file, line: line)
        }
        XCTAssertEqual(Array(merged.utf8), Array(expected.utf8), merged.debugDescription, file: file, line: line)
    }

    func testMergeKeepsTheLineEndsOfTheOwnFile() {
        let base = "1\n2\n3\n4\n5\n"
        let ours = "one\n2\n3\n4\n5\n"
        let theirs = "1\n2\n3\n4\nfive\nsix\n"
        let merged = "one\n2\n3\n4\nfive\nsix\n"
        assertMerge(base, ours, theirs, merged)
        assertMerge(windows(base), windows(ours), windows(theirs), windows(merged))
        assertMerge(base, windows(ours), theirs, windows(merged))
        assertMerge(windows(base), ours, windows(theirs), merged)
        assertMerge(base, ours, windows(theirs), merged)
        assertMerge(base, windows(base), theirs, windows(theirs))
    }

    func testMergeLeavesMixedLineEndsOfUntouchedLines() {
        let base = "1\n2\n3\n4\n5\n6\n7\n"
        assertMerge(base, "one\r\n2\n3\r\n4\r\n5\n6\r\n7\r\n", "1\n2\n3\n4\n5\nsix\n7\n",
                    "one\r\n2\n3\r\n4\r\n5\n6\r\n7\r\n".replacingOccurrences(of: "6", with: "six"))
        assertMerge(base, "0\n1\r\n2\n3\n4\r\n5\n6\n7\n", "1\n2\n3\n4\n5\n6\nseven\n", "0\n1\r\n2\n3\n4\r\n5\n6\nseven\n")
        assertMerge("a\rb\nc\nd\n", "a\rb\nc\nD\n", "A\nc\nd\n", "A\nc\nD\n")
    }

    func testMergeWithALastLineWithoutAnEnd() {
        assertMerge("a\nb\nc", "A\r\nb\r\nc", "a\nb\nC", "A\r\nb\r\nC")
        assertMerge("a\nb\nc", "A\r\nb\r\nc", "a\nb\nc\nd", "A\r\nb\r\nc\r\nd")
        assertMerge("a\nb\nc\n", "A\r\nb\r\nc\r\n", "a\nb\nc", "A\r\nb\r\nc")
        assertMerge("a\r\nb\r\nc", "a\nb\nc\n", "A\r\nb\r\nc", "A\nb\nc\n")
    }

    func testDiffAndReverseKeepEveryLineEnd() throws {
        let texts = ["a\nb\nc\nd\n", "a\r\nB\r\nc\r\nd\r\n", "a\r\nb\nc\r\nD", "a\nb\r\nc\r\nd\r", ""]
        for old in texts {
            for new in texts {
                let diff = try XCTUnwrap(LoomTextMerge.unifiedDiff(from: old, to: new, name: "screen.loom"))
                XCTAssertEqual(LoomTextMerge.reverse(diff, appliedTo: new).map { Array($0.utf8) }, Array(old.utf8), diff.debugDescription)
            }
        }
        let diff = try XCTUnwrap(LoomTextMerge.unifiedDiff(from: "a\r\nb\r\nc\r\n", to: "a\r\nB\r\nc\r\n", name: "x"))
        XCTAssertEqual(LoomTextMerge.lines(diff).filter { $0.hasPrefix("-") || $0.hasPrefix("+") }.count, 4)
    }
}
