import Foundation
import LoomCore
@testable import LoomTools
import XCTest

final class ScreenBudgetPortableTests: XCTestCase {
    private func document(_ kind: String) -> Document {
        Document(meta: LoomRecord(["presentation": .string(kind)]))
    }

    private func fixture(_ text: String, body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("example.loom")
        let budget = directory.appendingPathComponent("example.budget.json")
        try Data(text.utf8).write(to: budget)
        try body(file)
    }

    func testDefaultAndCompactBudgetsUsePresentation() throws {
        let screen = try LoomScreenBudget(Document(), file: nil)
        XCTAssertEqual(screen.kind, "screen")
        XCTAssertEqual(screen.limits, ["memoryMB": 32, "cpuMs": 200, "firstFrameMs": 100, "prepareMs": 50, "frameMs": 33.34, "hitches": 1])
        for kind in ["modal", "popover", "sheet"] {
            let compact = try LoomScreenBudget(document(kind), file: nil)
            XCTAssertEqual(compact.kind, kind)
            XCTAssertEqual(compact.limits, ["memoryMB": 12, "cpuMs": 80, "firstFrameMs": 50, "prepareMs": 25, "frameMs": 33.34, "hitches": 1])
        }
        XCTAssertEqual(try LoomScreenBudget(document("custom"), file: nil).limits, screen.limits)
    }

    func testSidecarOverridesOnlyNamedLimits() throws {
        try fixture("{\"cpuMs\":40.5,\"hitches\":2,\"memoryMB\":0}") { file in
            let budget = try LoomScreenBudget(document("sheet"), file: file)
            XCTAssertEqual(budget.kind, "sheet")
            XCTAssertEqual(budget.limits, ["memoryMB": 0, "cpuMs": 40.5, "firstFrameMs": 50, "prepareMs": 25, "frameMs": 33.34, "hitches": 2])
        }
    }

    func testCostSidecarIsOptionalAndStrict() throws {
        try fixture("{\"cpuMs\":40.5,\"cost\":{\"views\":10,\"layers\":4.5,\"workPerFrame\":8}}") { file in
            let budget = try LoomScreenBudget(document("screen"), file: file)
            XCTAssertEqual(budget.costLimits, ["views": 10, "layers": 4.5, "workPerFrame": 8])
            XCTAssertEqual(budget.costSource, "example.budget.json")
        }
        try fixture("{\"cost\":{\"unknown\":1}}") { file in
            XCTAssertThrowsError(try LoomScreenBudget(Document(), file: file)) { error in
                XCTAssertTrue(error is LoomToolError)
            }
        }
        try fixture("{\"cpuMs\":10}") { file in
            XCTAssertNil(try LoomScreenBudget(Document(), file: file).costSource)
        }
    }

    func testInvalidAndOversizedSidecarsAreRejected() throws {
        for text in ["{\"unknown\":1}", "{\"memoryMB\":-1}", "{\"hitches\":0.5}", "{\"frameMs\":1e309}", "{\"cpuMs\":\"12\"}", "{\"cpuMs\":true}", "{\"cost\":{\"blurs\":false}}", "{\"cost\":true}", "[]", "{", String(repeating: " ", count: 4096) + "{}"] {
            try fixture(text) { file in
                XCTAssertThrowsError(try LoomScreenBudget(Document(), file: file), text) { error in
                    XCTAssertTrue(error is LoomToolError)
                }
            }
        }
    }

    func testReportPreservesUpperMedianThresholdAndUnavailableMetrics() throws {
        var budget = try LoomScreenBudget(Document(), file: nil)
        budget.limits = ["cpuMs": 10, "frameMs": 5, "hitches": 1, "memoryMB": 32]
        let samples: [[String: Double]] = [
            ["cpuMs": 1, "frameMs": 1, "hitches": 0],
            ["cpuMs": 9, "frameMs": 2, "hitches": 1],
            ["cpuMs": 10, "frameMs": 7, "hitches": 2],
            ["cpuMs": 30, "frameMs": 9],
        ]
        let report = budget.report(samples)
        XCTAssertEqual(report["kind"] as? String, "screen")
        XCTAssertEqual(report["samples"] as? Int, 4)
        XCTAssertEqual(report["measured"] as? [String: Double], ["cpuMs": 10, "frameMs": 7, "hitches": 1])
        XCTAssertEqual(report["regressions"] as? [String], ["frameMs 7.000 > 5.000", "memoryMB unavailable"])
        XCTAssertEqual(report["passed"] as? Bool, false)
        let exact = budget.report([budget.limits])
        XCTAssertEqual(exact["passed"] as? Bool, true)
        XCTAssertEqual(exact["regressions"] as? [String], [])
        XCTAssertEqual(budget.report([])["regressions"] as? [String], ["cpuMs unavailable", "frameMs unavailable", "hitches unavailable", "memoryMB unavailable"])
    }
}
