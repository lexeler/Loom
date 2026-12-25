import Foundation
import LoomCompiler
@testable import LoomTools
import XCTest

final class CheckFixTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() {
        for directory in directories {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        directories = []
        super.tearDown()
    }

    private func folder() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-fix-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.append(directory)
        return directory
    }

    private func write(_ text: String, to directory: URL, as name: String = "screen.loom") throws -> URL {
        let file = directory.appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        return file
    }

    private func bytes(_ file: URL) throws -> [UInt8] { [UInt8](try Data(contentsOf: file)) }

    private func check(_ file: URL, fix: Bool = false) -> LoomPortableCommandLine.Result {
        LoomPortableCommandLine.run(["loomc", "check", file.path] + (fix ? ["--fix"] : []), currentDirectory: file.deletingLastPathComponent())
    }

    private let fade = "VStack {\n    Text(\"Saved\")\n        .keyframes(opacity: [1, 0], duration: 0.2)\n}\n"
    private let repaired = "VStack {\n    Text(\"Saved\")\n        .opacity(0).keyframes(opacity: [1, 0], duration: 0.2)\n}\n"

    // MARK: the rewrite

    func testARepairChangesOnlyItsOwnBytes() throws {
        let text = "// é 🙂 日本\nText(\"a\")\n    .keyframes(opacity: [1, 0], duration: 0.2)\n"
        let offset = text.utf16.distance(from: text.utf16.startIndex, to: text.range(of: "keyframes")!.lowerBound.samePosition(in: text.utf16)!)
        let result = try XCTUnwrap(LoomCheckFix.rewrite(Data(text.utf8), with: [CompileFix(offset: offset, old: "keyframes", new: "opacity(0).keyframes")]))
        XCTAssertEqual(String(decoding: result.data, as: UTF8.self), text.replacingOccurrences(of: "keyframes", with: "opacity(0).keyframes"))
        XCTAssertEqual(result.applied.count, 1)
        XCTAssertTrue(result.skipped.isEmpty)
    }

    func testARepairWhoseTextHasChangedIsNotWritten() throws {
        let data = Data("Text(\"a\").opacity(0)\n".utf8)
        let result = try XCTUnwrap(LoomCheckFix.rewrite(data, with: [CompileFix(offset: 5, old: "keyframes", new: "x")]))
        XCTAssertEqual(result.data, data)
        XCTAssertTrue(result.applied.isEmpty)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertNil(LoomCheckFix.rewrite(Data([0xFF, 0xFE, 0x00, 0xD8]), with: []))
    }

    func testTwoRepairsOfTheSamePlaceCountOnceAndOverlappingOnesWait() throws {
        let data = Data("ab keyframes cd".utf8)
        let one = CompileFix(offset: 3, old: "keyframes", new: "X.keyframes")
        let twin = one
        let overlapping = CompileFix(offset: 5, old: "yfram", new: "Y")
        let result = try XCTUnwrap(LoomCheckFix.rewrite(data, with: [one, twin, overlapping]))
        XCTAssertEqual(String(decoding: result.data, as: UTF8.self), "ab X.keyframes cd")
        XCTAssertEqual(result.applied, [one])
        XCTAssertEqual(result.skipped.map(\.fix), [overlapping])
    }

    func testAFileWithAByteOrderMarkKeepsIt() throws {
        let text = "Text(\"a\").keyframes(opacity: [1, 0], duration: 0.2)\n"
        let data = Data([0xEF, 0xBB, 0xBF] + Array(text.utf8))
        // the offset is counted in the text as Foundation reads it, with or without the mark
        let read = try XCTUnwrap(String(data: data, encoding: .utf8))
        let offset = read.utf16.distance(from: read.utf16.startIndex, to: read.range(of: "keyframes")!.lowerBound.samePosition(in: read.utf16)!)
        let result = try XCTUnwrap(LoomCheckFix.rewrite(data, with: [CompileFix(offset: offset, old: "keyframes", new: "opacity(0).keyframes")]))
        XCTAssertEqual([UInt8](result.data.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(String(decoding: result.data.dropFirst(3), as: UTF8.self), text.replacingOccurrences(of: "keyframes", with: "opacity(0).keyframes"))
    }

    // MARK: loomc check --fix

    func testFixWritesTheRepairOfTheGlitchCheckAndNothingElse() throws {
        let file = try write(fade, to: try folder())
        let before = check(file)
        XCTAssertTrue(before.stdout.contains("these keyframes end at opacity 0"), before.stdout)
        XCTAssertTrue(before.stdout.contains("1 can be repaired with --fix"), before.stdout)
        XCTAssertEqual(try bytes(file), Array(fade.utf8), "without --fix nothing is written")

        let fixed = check(file, fix: true)
        XCTAssertEqual(fixed.exitCode, 0, fixed.stdout)
        XCTAssertEqual(String(decoding: try bytes(file), as: UTF8.self), repaired)
        XCTAssertTrue(fixed.stdout.contains("--fix: repaired 1 place in 1 file"), fixed.stdout)
        XCTAssertFalse(fixed.stdout.contains("these keyframes end"), fixed.stdout)
        XCTAssertTrue(check(file).stdout.contains("0 warnings"))
    }

    func testFixTwiceGivesTheSameFileAndARightDocumentIsNotTouched() throws {
        let directory = try folder()
        let file = try write(fade, to: directory)
        _ = check(file, fix: true)
        let once = try bytes(file)
        let old = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        let second = check(file, fix: true)
        XCTAssertEqual(second.exitCode, 0, second.stdout)
        XCTAssertEqual(try bytes(file), once)
        XCTAssertTrue(second.stdout.contains("--fix: nothing to repair"), second.stdout)
        let modified = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        XCTAssertEqual(modified, old, "a document without a repair is not written")
    }

    func testSeveralFindingsInOneLineAndTwoTracksOfOneTimelineAreRepairedTogether() throws {
        let line = "HStack { Text(\"a\").keyframes(opacity: [1, 0], duration: 0.2); Text(\"b\").keyframes(opacity: [1, 0], scale: [1, 0.5], duration: 0.2) }\n"
        let file = try write(line, to: try folder())
        let result = check(file, fix: true)
        XCTAssertEqual(result.exitCode, 0, result.stdout)
        XCTAssertEqual(String(decoding: try bytes(file), as: UTF8.self),
                       "HStack { Text(\"a\").opacity(0).keyframes(opacity: [1, 0], duration: 0.2); Text(\"b\").opacity(0).scale(0.5).keyframes(opacity: [1, 0], scale: [1, 0.5], duration: 0.2) }\n")
        XCTAssertTrue(result.stdout.contains("repaired 2 places"), result.stdout)
        let again = try bytes(file)
        _ = check(file, fix: true)
        XCTAssertEqual(try bytes(file), again)
    }

    func testLineEndingsOfAWindowsFileStayAsTheyAre() throws {
        let text = fade.replacingOccurrences(of: "\n", with: "\r\n")
        let file = try write(text, to: try folder())
        XCTAssertEqual(check(file, fix: true).exitCode, 0)
        XCTAssertEqual(String(decoding: try bytes(file), as: UTF8.self), repaired.replacingOccurrences(of: "\n", with: "\r\n"))
    }

    func testFindingsWithoutACertainRepairAreOnlyShown() throws {
        let cases = [
            // the view says something about its opacity already
            "VStack {\n    Text(\"a\").opacity(0.5).keyframes(opacity: [1, 0], duration: 0.2)\n}\n",
            // the end depends on a condition
            "state on = false\nVStack {\n    Text(\"a\").keyframes(opacity: on ? [1, 0] : [], duration: 0.2)\n}\n",
            // a component is used by other views too
            "component Ghost(t) { Text(t).keyframes(opacity: [1, 0], duration: 0.2) }\nVStack { Ghost(t: \"a\") }\n",
        ]
        for text in cases {
            let file = try write(text, to: try folder())
            let result = check(file, fix: true)
            XCTAssertTrue(result.stdout.contains("these keyframes end"), "\(text)\n\(result.stdout)")
            XCTAssertEqual(try bytes(file), Array(text.utf8), text)
        }
    }

    func testADocumentWithAnErrorIsNotWritten() throws {
        let text = fade + "Text(missing)\n"
        let file = try write(text, to: try folder())
        let result = check(file, fix: true)
        XCTAssertEqual(result.exitCode, 1, result.stdout)
        XCTAssertEqual(try bytes(file), Array(text.utf8))
    }

    func testAnErrorOfTheSameFileStopsItsRepairsButNotThoseOfOtherFiles() throws {
        let directory = try folder()
        let broken = try write(fade, to: directory, as: "a.loom")
        let good = try write(fade, to: directory, as: "b.loom")
        let fix = CompileFix(offset: fade.utf16.distance(from: fade.utf16.startIndex, to: fade.range(of: "keyframes")!.lowerBound.samePosition(in: fade.utf16)!), old: "keyframes", new: "opacity(0).keyframes")
        func issue(_ file: URL, _ severity: String, _ fix: CompileFix?) -> LoomCheckIssue {
            LoomCheckIssue(file: file.path, line: 3, column: 10, severity: severity, message: "m", fix: fix)
        }
        let report = LoomCheckReport(files: 2, checked: 2, nodes: 0, errors: 1, warnings: 2, skipped: 0,
                                     issues: [issue(broken, "warning", fix), issue(broken, "error", nil), issue(good, "warning", fix)],
                                     message: "report", costs: [:], costLimits: [:], costLimitSources: [:], costRegressions: [:])
        let result = try LoomCheckFix.apply(to: report) { report }
        XCTAssertEqual(try bytes(broken), Array(fade.utf8))
        XCTAssertEqual(String(decoding: try bytes(good), as: UTF8.self), repaired)
        XCTAssertEqual(result.fixed, ["\(good.path):3:10"])
        XCTAssertTrue(result.message.contains("has an error, so nothing was written"), result.message)
    }

    func testAFileThatCannotBeWrittenIsReportedAndLeftAlone() throws {
        let directory = try folder()
        let file = try write(fade, to: directory)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        try XCTSkipIf(FileManager.default.isWritableFile(atPath: directory.path), "this user can write to read-only folders")
        let result = check(file, fix: true)
        XCTAssertEqual(result.exitCode, 1, result.stdout)
        XCTAssertTrue(result.stdout.contains("--fix could not write this file"), result.stdout)
        XCTAssertEqual(try bytes(file), Array(fade.utf8))
    }

    func testJSONNamesTheRepairedPlaces() throws {
        let file = try write(fade, to: try folder())
        let result = LoomPortableCommandLine.run(["loomc", "check", file.path, "--fix", "--json"], currentDirectory: file.deletingLastPathComponent())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(object["fixed"] as? [String], ["\(file.path):3:10"])
        XCTAssertEqual(object["ok"] as? Bool, true)
    }
}
