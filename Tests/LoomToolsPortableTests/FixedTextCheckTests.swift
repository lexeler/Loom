import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class FixedTextCheckTests: XCTestCase {
    private func lines(_ source: String) throws -> [Int] {
        FixedTextCheck.sites(try LoomCompiler.compile(source)).map(\.line)
    }

    func testTranslatedTextInAFixedBoxWarns() throws {
        XCTAssertEqual(try lines("""
        VStack {
            Text(l10n("Settings.Title")).frame(width: 80, height: 18)
            Text(l10nPlural("Inbox.Messages", 2)).frame(80, height: 18)
            Text(l10n("Settings.Title")).frame(width: 80.5, height: 18.5)
        }
        """), [2, 3, 4])
    }

    func testTextThatCanGrowOrHasARuleForItsLinesDoesNotWarn() throws {
        XCTAssertEqual(try lines("""
        state width = 80
        VStack {
            Text(l10n("Settings.Title")).frame(width: 80)
            Text(l10n("Settings.Title")).frame(height: 18)
            Text(l10n("Settings.Title")).frame(width: width, height: 18)
            Text(l10n("Settings.Title")).frame(width: 80, height: 18).lineLimit(1)
            Text(l10n("Settings.Title")).frame(width: 80, height: 18).lineBreak(.middle)
            Text(l10n("Settings.Title")).frame(width: 80, minHeight: 18)
            Text("12:30").frame(width: 80, height: 18)
        }
        """), [])
    }

    func testAComponentUsedTwiceWarnsOnce() throws {
        XCTAssertEqual(try lines("""
        component Label() { Text(l10n("Settings.Title")).frame(width: 80, height: 18) }
        VStack { Label(); Label() }
        """), [1])
    }

    func testOnlyCheckReportsIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fixed-text-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("VStack {\n    Text(l10n(\"Settings.Title\")).frame(width: 80, height: 18)\n}\n".utf8).write(to: folder.appendingPathComponent("screen.loom"))
        let check = LoomPortableCommandLine.run(["loomc", "check", "screen.loom", "--json"], currentDirectory: folder)
        XCTAssertEqual(check.exitCode, 0, check.stdout + check.stderr)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(check.stdout.utf8)) as? [String: Any])
        let issues = try XCTUnwrap(payload["issues"] as? [[String: Any]]).filter { $0["message"] as? String == FixedTextCheck.message }
        XCTAssertEqual(issues.map { $0["line"] as? Int }, [2])
        XCTAssertEqual(issues.first?["severity"] as? String, "warning")
        let compile = LoomPortableCommandLine.run(["loomc", "screen.loom", "-o", "screen.loomb"], currentDirectory: folder)
        XCTAssertEqual(compile.exitCode, 0, compile.stdout + compile.stderr)
        XCTAssertFalse((compile.stdout + compile.stderr).contains("Translated text in a fixed width"))
    }
}
