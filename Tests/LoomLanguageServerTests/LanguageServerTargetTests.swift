import Foundation
import XCTest

final class LanguageServerTargetTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func testOnlyTheProgramsLinkTheServer() throws {
        let manifest = try String(contentsOf: root.appendingPathComponent("Package.swift"), encoding: .utf8)
        let name = "\"LoomLanguageServer\""
        var users: Set<String> = []
        for line in manifest.split(whereSeparator: \.isNewline) where line.contains(name) {
            XCTAssertFalse(line.contains(".library("), String(line))
            guard let start = line.range(of: "arget(name: \""), let dependencies = line.range(of: "dependencies: ["), line[dependencies.upperBound...].contains(name) else { continue }
            users.insert(String(line[start.upperBound...].prefix { $0 != "\"" }))
        }
        XCTAssertEqual(users, ["LoomCommandLine", "LoomLanguageServerTests", "loomc"])
    }

    func testTheLibrariesOfAnAppDoNotNameTheServer() throws {
        for library in ["LoomCompiler", "LoomTools"] {
            let folder = root.appendingPathComponent("Sources/" + library)
            let files = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            XCTAssertGreaterThan(files.count, 10)
            for file in files {
                let text = try String(contentsOf: file, encoding: .utf8)
                XCTAssertFalse(text.contains("LanguageServer") || text.contains("LoomDocumentNames"), file.lastPathComponent)
            }
        }
    }
}
