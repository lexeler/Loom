#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import LoomUI
import XCTest

final class PreviewCheckTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-preview-check-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func title(_ width: Int) throws -> Document {
        try LoomCompiler.compile("VStack { Text(\"Skin name\").lineLimit(1).frame(width: \(width), height: 20).id(\"title\") }")
    }

    private func check(_ document: Document) throws -> LoomPreviewCheck {
        LoomPreviewCheck(try LoomDeveloperTools().makeSession(document, scenario: LoomScenario()).view, started: ProcessInfo.processInfo.systemUptime)
    }

    private func budget(_ source: String, _ scenario: LoomScenario = LoomScenario(), limits: String) throws -> [String: Any] {
        try Data(limits.utf8).write(to: folder.appendingPathComponent("screen.budget.json"))
        return try LoomDeveloperTools().measureBudget(LoomCompiler.compile(source), file: folder.appendingPathComponent("screen.loom"), scenario: scenario,
                                                      registry: .standard, trust: .app)
    }

    private let generous = #"{"memoryMB": 1e9, "cpuMs": 1e9, "firstFrameMs": 1e9, "prepareMs": 1e9, "frameMs": 1e9, "hitches": 1000}"#

    func testOnlyNewLayoutFaultsFailAPreview() throws {
        let wide = try check(title(180)), narrow = try check(title(12))
        let worse = narrow.compare(with: wide, limit: .infinity)
        XCTAssertEqual(worse["passed"] as? Bool, false)
        XCTAssertEqual((worse["newFindings"] as? [[String: Any]])?.isEmpty, false)
        XCTAssertEqual((worse["changes"] as? [[String: Any]])?.isEmpty, false)
        let same = narrow.compare(with: narrow, limit: .infinity)
        XCTAssertEqual(same["passed"] as? Bool, true)
        XCTAssertEqual((same["newFindings"] as? [[String: Any]])?.count, 0)
        XCTAssertEqual(narrow.compare(with: nil, limit: .infinity)["passed"] as? Bool, false)
    }

    func testAFirstFrameOverTheLimitFailsAPreview() throws {
        let wide = try check(title(180))
        XCTAssertEqual(wide.compare(with: wide, limit: .infinity)["passed"] as? Bool, true)
        XCTAssertEqual(wide.compare(with: wide, limit: -1)["passed"] as? Bool, false)
        XCTAssertEqual(wide.compare(with: wide)["limitMs"] as? Double, 500)
    }

    func testSamplesAreComparedInEveryTheme() throws {
        var themes: [Bool] = []
        let samples = try [180, 12].map { width in
            (try title(width), { (theme: LoomTheme) -> LoomUIContext in
                themes.append(theme.isDark)
                return LoomUIContext(theme: theme, localize: { $0 })
            })
        }
        let result = try LoomPreviewCheck.compareSamples(samples, themes: [("Day", .light), ("Night", .dark)])
        XCTAssertEqual(result["passed"] as? Bool, false)
        let previews = try XCTUnwrap(result["previews"] as? [[String: Any]])
        XCTAssertEqual(previews.map { $0["theme"] as? String }, ["Day", "Night"])
        XCTAssertEqual(Set(themes.prefix(themes.count / 2)), [false])
        XCTAssertEqual(Set(themes.suffix(themes.count / 2)), [true])
        for preview in previews {
            XCTAssertEqual((preview["newFindings"] as? [[String: Any]])?.isEmpty, false)
            let budget = try XCTUnwrap(preview["budget"] as? [String: Any])
            XCTAssertEqual((budget["measured"] as? [String: Double])?.keys.sorted(), ["cpuMs", "firstFrameMs", "frameMs", "hitches", "memoryMB", "prepareMs"])
        }
        XCTAssertThrowsError(try LoomPreviewCheck.compareSamples([], themes: [("Day", .light)]))
        XCTAssertThrowsError(try LoomPreviewCheck.compareSamples(samples, themes: []))
    }

    func testABudgetScrollsAndUpdatesTheScreen() throws {
        let list = "state rows = 60\nScroll { VStack { for i in range(rows) { Text(\"Row \\(i)\").frame(height: 30) } } }.fillWidth().fillHeight()"
        let reopened = try budget(list, limits: generous)
        XCTAssertEqual(reopened["passed"] as? Bool, true, "\(reopened)")
        XCTAssertEqual(reopened["scroll"] as? Bool, true)
        XCTAssertEqual(reopened["switch"] as? String, "reopen")
        XCTAssertEqual(reopened["samples"] as? Int, 3)
        var scenario = LoomScenario()
        scenario.update = ["rows": .int(2)]
        XCTAssertEqual(try budget(list, scenario, limits: generous)["switch"] as? String, "mock update")
        XCTAssertEqual(try budget("Text(\"Short\")", limits: generous)["scroll"] as? Bool, false)
    }

    func testABudgetOverItsLimitNamesTheReason() throws {
        let report = try budget("Text(\"Short\")", limits: #"{"memoryMB": 1e9, "cpuMs": 0, "firstFrameMs": 1e9, "prepareMs": 1e9, "frameMs": 1e9, "hitches": 1000}"#)
        XCTAssertEqual(report["passed"] as? Bool, false)
        XCTAssertEqual((report["regressions"] as? [String])?.map { $0.prefix(6) }, ["cpuMs "])
    }

    #if os(Linux)
    func testMemoryIsWhatTheProcessKeepsForItself() {
        let status = "VmRSS:\t  90000 kB\nRssAnon:\t  1200 kB\nRssFile:\t  80000 kB\nVmSwap:\t   34 kB\nThreads:\t4\n"
        XCTAssertEqual(LoomProcessLoad.privateKB(ofStatus: status), 1234)
        XCTAssertGreaterThan(LoomProcessLoad.footprintKB(), 0)
        XCTAssertGreaterThan(LoomProcessLoad.cpuMilliseconds(), 0)
    }
    #endif

    func testAPreviewSkinStylesTheContext() {
        let skin = LoomPreviewSkin(prelude: "let gap = 8") { context in
            var context = context
            context.maximumElements = 12
            return context
        }
        XCTAssertEqual(skin.prelude, "let gap = 8")
        XCTAssertEqual(skin.style(LoomUIContext(theme: .light, localize: { $0 })).maximumElements, 12)
    }

    func testADraftMovesOnlyAfterItWasWritten() throws {
        let history = LoomDraftHistory(), file = folder.appendingPathComponent("draft.tgskin")
        let a = Data("a".utf8), b = Data("b".utf8), params = ["component": "Label"]
        XCTAssertThrowsError(try history.save(file, original: a, candidate: b, method: "skin_override", params: params) { throw LoomToolError("disk") })
        XCTAssertEqual(history.report(file, original: a)["current"] as? Int, 0)
        _ = try history.save(file, original: a, candidate: b, method: "skin_override", params: params) {}
        var focused = ""
        XCTAssertEqual(try history.restore(file, original: b, method: "skin_undo", params: [:], probe: { focused = $0 + "." + $1 }), a)
        XCTAssertEqual(focused, "component.Label")
        XCTAssertThrowsError(try history.save(file, original: b, candidate: b, method: "skin_undo", params: [:]) {})
        _ = try history.save(file, original: b, candidate: a, method: "skin_undo", params: [:]) {}
        XCTAssertEqual(try history.restore(file, original: a, method: "skin_redo", params: [:]), b)
        XCTAssertNil(try history.restore(file, original: a, method: "skin_override", params: params))
        XCTAssertThrowsError(try history.restore(file, original: Data("external".utf8), method: "skin_goto", params: ["version": "1"]))
        history.remove(file)
        XCTAssertThrowsError(try history.restore(file, original: a, method: "skin_redo", params: [:]))
    }
}
#endif
