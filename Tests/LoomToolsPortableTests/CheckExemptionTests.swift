import Foundation
@testable import LoomTools
import XCTest

final class CheckExemptionTests: XCTestCase {
    private var directory = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-exempt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func issues(_ text: String, fix: Bool = false) throws -> [LoomCheckIssue] {
        try report(text, fix: fix).issues
    }

    private func report(_ text: String, fix: Bool = false) throws -> LoomCheckReport {
        let file = directory.appendingPathComponent("screen.loom")
        try Data(text.utf8).write(to: file)
        return try LoomPortableCheck.check(path: file, root: nil, currentDirectory: directory, fix: fix)
    }

    private func places(_ found: [LoomCheckIssue]) -> [String] {
        found.map { "\($0.line ?? 0) \($0.check ?? "-")" }.sorted()
    }

    private let chip = "Text(l10n(\"Badge.Count\")).frame(width: 24, height: 24)"

    func testAWarningIsNamedAfterItsCheck() throws {
        XCTAssertEqual(places(try issues("VStack {\n    \(chip)\n}\n")), ["2 fixed-text"])
    }

    func testAnExemptionOnTheLineOrTheLineAboveDropsThatWarning() throws {
        XCTAssertEqual(try issues("VStack {\n    \(chip) // loom check: allow fixed-text: a number in a round badge\n}\n"), [])
        XCTAssertEqual(try issues("VStack {\n    // loom check: allow fixed-text: a number in a round badge\n    \(chip)\n}\n"), [])
    }

    func testAnExemptionDropsOnlyItsCheckAtItsPlace() throws {
        let text = """
        VStack {
            \(chip) // loom check: allow fixed-text: a number in a round badge
            \(chip)
            Text("a\\qb")
        }
        """
        XCTAssertEqual(places(try issues(text)), ["3 fixed-text", "4 string-escape"])
        XCTAssertEqual(places(try issues("VStack {\n    \(chip) // loom check: allow string-escape: not this one\n}\n")), ["2 -", "2 fixed-text"])
    }

    func testAnExemptionOnTheLineAboveDoesNotReachTheLineAfterTheNext() throws {
        XCTAssertEqual(places(try issues("VStack {\n    // loom check: allow fixed-text: a badge\n    Text(\"1\")\n    \(chip)\n}\n")), ["2 -", "4 fixed-text"])
    }

    func testAnExemptionWithoutAReasonWarnsAndExemptsNothing() throws {
        for form in ["allow fixed-text", "allow fixed-text:", "allow fixed-text:   "] {
            XCTAssertEqual(places(try issues("VStack {\n    \(chip) // loom check: \(form)\n}\n")), ["2 -", "2 fixed-text"], form)
        }
        let message = try XCTUnwrap(issues("VStack {\n    \(chip) // loom check: allow fixed-text\n}\n").first { $0.check == nil }?.message)
        XCTAssertTrue(message.contains("no reason"), message)
    }

    func testAnUnknownNameOrAnUnknownFormWarns() throws {
        let unknown = try issues("VStack {\n    \(chip) // loom check: allow fixed-txt: a badge\n}\n")
        XCTAssertEqual(places(unknown), ["2 -", "2 fixed-text"])
        XCTAssertTrue(try XCTUnwrap(unknown.first { $0.check == nil }?.message).contains("fixed-txt"))
        XCTAssertEqual(places(try issues("VStack {\n    \(chip) // loom check: ignore fixed-text: a badge\n}\n")), ["2 -", "2 fixed-text"])
    }

    func testAnExemptionThatMatchesNothingWarns() throws {
        let stale = try issues("VStack {\n    Text(\"12:30\").frame(width: 24, height: 24) // loom check: allow fixed-text: a badge\n}\n")
        XCTAssertEqual(places(stale), ["2 -"])
        XCTAssertEqual(stale.first?.severity, "warning")
        XCTAssertEqual(stale.first?.column, 48)
        XCTAssertTrue(try XCTUnwrap(stale.first?.message).contains("matches no fixed-text warning"))
    }

    func testTheMarkerInsideAStringIsNotAnExemption() throws {
        XCTAssertEqual(try issues("VStack {\n    Text(\"// loom check: allow fixed-text\")\n}\n"), [])
    }

    func testACompilerWarningCanBeExempted() throws {
        let text = "VStack {\n    Text(\"a\\qb\")%@\n}\n"
        XCTAssertEqual(places(try issues(text.replacingOccurrences(of: "%@", with: ""))), ["2 string-escape"])
        XCTAssertEqual(try issues(text.replacingOccurrences(of: "%@", with: " // loom check: allow string-escape: the text is a path")), [])
    }

    func testFixLeavesAnExemptedPlaceAlone() throws {
        let fade = "VStack {\n    Text(\"Saved\")\n        .keyframes(opacity: [1, 0], duration: 0.2)%@\n}\n"
        let found = try report(fade.replacingOccurrences(of: "%@", with: ""), fix: true)
        XCTAssertEqual(found.repaired.count, 1)
        let exempted = fade.replacingOccurrences(of: "%@", with: " // loom check: allow timeline-end: it fades out on purpose")
        let kept = try report(exempted, fix: true)
        XCTAssertEqual(kept.repaired.count, 0)
        XCTAssertEqual(kept.issues, [])
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("screen.loom"), encoding: .utf8), exempted)
    }

    func testAnAnimatedLayoutWarningCanBeExempted() throws {
        let rows = (1...11).map { "Text(\"\($0)\")" }.joined(separator: "; ")
        let screen = "state w = 100\nVStack {\n    VStack { \(rows) }.frame(width: w)%@\n    Button(\"Go\") { withAnimation(0.3) { w = 300 } }\n}\n"
        XCTAssertEqual(places(try issues(screen.replacingOccurrences(of: "%@", with: ""))), ["3 animated-layout"])
        XCTAssertEqual(try issues(screen.replacingOccurrences(of: "%@", with: " // loom check: allow animated-layout: the header must grow with its rows")), [])
    }

    func testJSONNamesTheCheck() throws {
        let found = try issues("VStack {\n    \(chip)\n}\n")
        XCTAssertEqual(found.first?.dictionary["check"] as? String, "fixed-text")
    }
}
