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
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func baseline() throws -> Baseline {
        try JSONDecoder().decode(Baseline.self, from: Data(contentsOf: root.appendingPathComponent("Tests/Fixtures/one-implementation.json")))
    }

    private func swiftFiles(in folder: String) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: root.appendingPathComponent(folder).path)
            .map { $0.replacingOccurrences(of: "\\", with: "/") }.filter { $0.hasSuffix(".swift") }.sorted()
    }

    func testEveryDesktopFileIsListed() throws {
        let baseline = try baseline(), files = try swiftFiles(in: Self.desktop)
        let known = Set(baseline.controls).union(baseline.shell.keys).union(baseline.drawing.keys)
        XCTAssertEqual(known.count, baseline.controls.count + baseline.shell.count + baseline.drawing.count, "a file is listed twice in Tests/Fixtures/one-implementation.json")
        for file in files where !known.contains(file) {
            XCTFail("\(file) is new in LoomDesktop. \(baseline.rule)")
        }
        for file in known.subtracting(files).sorted() {
            XCTFail("\(file) is gone: take it out of Tests/Fixtures/one-implementation.json")
        }
        for (file, reason) in baseline.shell.merging(baseline.drawing, uniquingKeysWith: { $1 }) {
            XCTAssertFalse(reason.trimmingCharacters(in: .whitespaces).isEmpty, "\(file) is listed without a reason")
        }
    }

    func testScreenDoesNotGrow() throws {
        let baseline = try baseline(), most = baseline.mostLinesOfScreen
        let lines = try Data(contentsOf: root.appendingPathComponent(Self.desktop + "/Screen.swift")).filter { $0 == 10 }.count
        XCTAssertLessThanOrEqual(lines, most, "Screen.swift of LoomDesktop grew. \(baseline.rule)")
        XCTAssertGreaterThan(lines + Self.slack, most, "Screen.swift shrank to \(lines) lines: set mostLinesOfScreen in Tests/Fixtures/one-implementation.json")
    }
}
