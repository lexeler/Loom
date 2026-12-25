import Foundation
import XCTest

final class OneImplementationRatchetTests: XCTestCase {
    struct Baseline: Decodable {
        let rule: String
        let mostLinesOfScreen: Int
        let shell: [String: String]
        let drawing: [String: String]
        let controls: [String]
    }

    private static let slack = 200
    private static let desktop = "Devkit/desktop/Sources/LoomDesktop"
    private static let renderer = "Sources/LoomUI/Renderer"
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func baseline() throws -> Baseline {
        try JSONDecoder().decode(Baseline.self, from: Data(contentsOf: root.appendingPathComponent("Tests/Fixtures/one-implementation.json")))
    }

    private func swiftFiles(in folder: String) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: root.appendingPathComponent(folder).path)
            .map { $0.replacingOccurrences(of: "\\", with: "/") }.filter { $0.hasSuffix(".swift") }.sorted()
    }

    func testEveryFileOfTheShellAndTheRendererIsListed() throws {
        let baseline = try baseline()
        try check(Self.desktop, against: Array(baseline.shell.keys), baseline.rule)
        try check(Self.renderer, against: baseline.controls + baseline.drawing.keys, baseline.rule)
        for (file, reason) in baseline.shell.merging(baseline.drawing, uniquingKeysWith: { $1 }) {
            XCTAssertFalse(reason.trimmingCharacters(in: .whitespaces).isEmpty, "\(file) is listed without a reason")
        }
    }

    private func check(_ folder: String, against list: [String], _ rule: String) throws {
        let files = try swiftFiles(in: folder), known = Set(list)
        XCTAssertEqual(known.count, list.count, "a file of \(folder) is listed twice in Tests/Fixtures/one-implementation.json")
        for file in files where !known.contains(file) {
            XCTFail("\(file) is new in \(folder). \(rule)")
        }
        for file in known.subtracting(files).sorted() {
            XCTFail("\(file) is gone from \(folder): take it out of Tests/Fixtures/one-implementation.json")
        }
    }

    func testScreenDoesNotGrow() throws {
        let baseline = try baseline(), most = baseline.mostLinesOfScreen
        let lines = try Data(contentsOf: root.appendingPathComponent(Self.renderer + "/Screen.swift")).filter { $0 == 10 }.count
        XCTAssertLessThanOrEqual(lines, most, "Screen.swift grew. \(baseline.rule)")
        XCTAssertGreaterThan(lines + Self.slack, most, "Screen.swift shrank to \(lines) lines: set mostLinesOfScreen in Tests/Fixtures/one-implementation.json")
    }
}
