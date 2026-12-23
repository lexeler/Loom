import Foundation
import XCTest
import LoomCompiler
@_spi(LoomTools) import LoomCore
@testable import LoomTools

final class ContractAndRecordingPortableTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 20, height: 12) }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private func makePortableContractHost(_ document: Document) -> LoomContractHost {
        let session = LoomLayoutSession(document: document, measurer: Measurer(), libraries: .standard, trust: .user)
        let delegate = EmitBox()
        session.runtime.delegate = delegate
        return LoomContractHost(
            runtime: session.runtime,
            update: {
                _ = session.layout(in: CGSize(width: 400, height: 640))
            },
            setOnEmit: { handler in
                delegate.onEmit = handler
                session.runtime.delegate = delegate
            }
        )
    }

    private final class EmitBox: LoomRuntimeDelegate {
        var onEmit: ((String, [Value]) -> Void)?
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            onEmit?(name, args)
        }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    func testPortableContractTestsCatchValidBrokenAndConditionalFailures() throws {
        let contract = LoomComponentContract(
            name: "Probe",
            family: "test",
            version: 1,
            summary: "",
            parameters: ["h = 32"],
            events: ["open": [0]],
            ids: ["press"],
            roles: ["button"],
            sizes: ["press": ["height": "h"]],
            sample: ""
        )
        let valid = try LoomContractTests.run(
            ["Probe": contract],
            prelude: #"component Probe(h = 32) { Text("Open").frame(height: h).id("press").accessibility(role: "button").onTap { emit("open") } }"#,
            makeHost: makePortableContractHost
        )
        XCTAssertEqual(valid["passed"] as? Bool, true, "\(valid)")
        XCTAssertEqual(valid["checked"] as? Int, 1)
        XCTAssertEqual(valid["events"] as? Int, 1)

        let broken = try LoomContractTests.run(
            ["Probe": contract],
            prelude: #"component Probe(h = 32) { Text("Open").frame(height: 10).id("press") }"#,
            makeHost: makePortableContractHost
        )
        XCTAssertEqual(broken["passed"] as? Bool, false)
        let failureText = String(describing: broken["failures"])
        XCTAssertTrue(failureText.contains("event missing"), failureText)
        XCTAssertTrue(failureText.contains("missing role"), failureText)
        XCTAssertTrue(failureText.contains("measured"), failureText)

        let conditionalContract = LoomComponentContract(
            name: "Opt",
            family: "test",
            version: 1,
            summary: "",
            parameters: [],
            events: ["open": [0]],
            ids: ["label"],
            roles: [],
            sample: ""
        )
        let prelude = #"component Opt() { Text("Hi").id("label") }"#
        let compared = try LoomContractTests.run(
            ["Opt": conditionalContract],
            prelude: prelude,
            reference: prelude,
            makeHost: makePortableContractHost
        )
        XCTAssertEqual(compared["passed"] as? Bool, true, "\(compared)")
        let conditional = try XCTUnwrap(compared["conditional"] as? [String: [String]])
        XCTAssertEqual(conditional["Opt"], ["event missing open"])
    }

    func testPortableRecordingTraceValidationRingEvictionReplayAndExport() throws {
        let sensitive = try LoomCompiler.compile("""
        meta sensitive = true
        Text("Secret")
        """)
        XCTAssertThrowsError(try LoomRecordingTrace<Int>(document: sensitive, seconds: 10, live: false))

        let document = try LoomCompiler.compile("""
        state n = 1
        state label = "Alice"
        on advance() { n = n + 1; label = "Bob" }
        Text(label).id("name")
        """)
        XCTAssertThrowsError(try LoomRecordingTrace<Int>(document: document, seconds: 0, live: false))
        XCTAssertThrowsError(try LoomRecordingTrace<Int>(document: document, seconds: 61, live: false))

        var now = 0.0
        let trace = try LoomRecordingTrace<Int>(document: document, seconds: 1, live: false, clock: { now })
        let session = LoomLayoutSession(document: document, measurer: Measurer(), libraries: .standard, trust: .app)
        let runtime = session.runtime
        try trace.attach(to: runtime)
        XCTAssertTrue(trace.isAttached(to: runtime))
        XCTAssertThrowsError(try trace.attach(to: runtime))

        func rows(for label: String) -> [[String: Any]] {
            [["kind": "text", "id": "name", "text": label, "depth": 0, "frame": [0, 0, 120, 20]]]
        }

        for step in 1...3 {
            now = Double(step)
            runtime.handle("advance")
            _ = session.layout(in: CGSize(width: 320, height: 240))
            trace.capture(size: CGSize(width: 320, height: 240), slots: runtime.slots, scroll: step, scrollKey: nil, rows: rows(for: "Bob"))
        }
        XCTAssertEqual(trace.frames.count, 2)
        trace.detach()
        XCTAssertFalse(trace.isAttached(to: runtime))

        let last = try trace.replay(index: -1, anonymize: false, recording: false) { _, state in
            let text = state["label"]?.asString ?? ""
            return (rows(for: text), rows(for: text))
        }
        XCTAssertEqual(last["step"] as? Int, 1)
        XCTAssertEqual(last["matched"] as? Bool, true)
        XCTAssertEqual(last["geometryMatched"] as? Bool, true)
        XCTAssertEqual(last["complete"] as? Bool, true)
        XCTAssertEqual((last["state"] as? [String: Any])?["n"] as? Int, 4)
        XCTAssertEqual((last["state"] as? [String: Any])?["label"] as? String, "Bob")

        let prior = try trace.replay(direction: "back", anonymize: true, recording: false) { _, state in
            let text = state["label"]?.asString ?? ""
            return (rows(for: text), rows(for: text))
        }
        XCTAssertEqual(prior["step"] as? Int, 0)
        XCTAssertEqual(prior["anonymized"] as? Bool, true)
        XCTAssertEqual((prior["state"] as? [String: Any])?["label"] as? String, "xxx")
        let tree = try XCTUnwrap(prior["tree"] as? [[String: Any]])
        XCTAssertEqual(Set(tree.first?.keys.map { $0 } ?? []), ["kind", "frame", "depth"])

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("loom-rec-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let exportedPath = try trace.export(to: tempDir)
        let exported = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: exportedPath))) as? [String: Any])
        XCTAssertEqual(exported["anonymized"] as? Bool, true)
        XCTAssertEqual((exported["steps"] as? [[String: Any]])?.count, 2)
    }

    func testProfileSummarySupportsCustomCountUnit() {
        let phase = LoomProfileReport.Phase(
            name: "open",
            instructions: nil,
            milliseconds: 5.0,
            memoryDeltaBytes: 1024,
            layers: 12,
            flatLayers: 7,
            evaluations: 20,
            renderPasses: 1,
            elementEvaluations: [:],
            dirtyCauses: [:],
            renderCauses: [:],
            scrollDistance: 0
        )
        let report = LoomProfileReport(scenario: "default", instrumentationAvailable: true, updateSlots: [], phases: [phase])
        XCTAssertTrue(report.summary(top: 5, unavailableReason: "macOS only").contains("12 layers (7 flat)"))
        XCTAssertTrue(report.summary(top: 5, unavailableReason: "macOS only", countUnit: "elements").contains("12 elements (7 flat)"))
    }
}
