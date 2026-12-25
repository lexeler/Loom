import Foundation
import LoomCompiler
import LoomCore
@testable import LoomTools
import LoomUI
import XCTest

final class LoomPreviewPaneTests: XCTestCase {
    private static let counter = "state count = 0\non poke() { count = count + 1; emit(\"poked\", count) }\nVStack { Text(\"Count \\(count)\").id(\"title\") }"
    private var pane: LoomPreviewPane!
    private let compilers = (LoomCompilation.compile, LoomCompilation.compileWithModules)

    override func setUp() {
        LoomCompilation.useCompiler { _ in nil }
    }

    override func tearDown() {
        pane?.release()
        pane = nil
        LoomEditorConsent.installed = nil
        (LoomCompilation.compile, LoomCompilation.compileWithModules) = compilers
    }

    private func open(_ source: String = LoomPreviewPaneTests.counter, change: (inout LoomEditorConfiguration) -> Void = { _ in }) {
        var configuration = LoomEditorConfiguration(title: "Preview", source: source, context: LoomUIContext(theme: .light, localize: { $0 }))
        change(&configuration)
        pane = LoomPreviewPane(configuration: configuration, frame: CGRect(x: 0, y: 0, width: 480, height: 400))
        update(source)
    }

    private func wait(_ what: String, until done: @escaping () -> Bool) {
        let expectation = expectation(description: what)
        var isDone = false
        pane.onChange = {
            guard !isDone, done() else { return }
            isDone = true
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 20)
        pane.onChange = nil
    }

    private func update(_ source: String) {
        pane.update(source: source, immediately: true)
        wait("compiled") { true }
    }

    func testTheDocumentRunsAndItsStateCanBeSet() throws {
        open()
        let preview = try XCTUnwrap(pane.preview)
        XCTAssertNotNil(preview.superview)
        XCTAssertEqual(preview.frame, CGRect(x: 0, y: 0, width: 480, height: 400))
        XCTAssertEqual(pane.stateSlots, [LoomPreviewStateSlot(name: "count", value: "0")])
        try pane.setState("count", literal: "5")
        try pane.setState("missing", literal: "5")
        XCTAssertEqual(pane.stateSlots.first?.value, "5")
        XCTAssertThrowsError(try pane.setState("count", literal: "("))
        XCTAssertEqual(pane.treeRows.map(\.kind), ["vstack", "text"])
        XCTAssertEqual(pane.treeRows.map(\.identifier), ["", "title"])
        XCTAssertEqual(pane.treeRows.first?.frame, CGRect(x: 0, y: 0, width: 480, height: 400))
        pane.maxTreeRows = 1
        XCTAssertEqual(pane.treeRows.count, 1)
    }

    func testEventsAreListedAndCleared() throws {
        open()
        for _ in 0..<3 { _ = pane.preview?.runtime.handle("poke") }
        XCTAssertEqual(pane.events.map(\.name), ["poked", "poked", "poked"])
        XCTAssertEqual(pane.events.map(\.arguments), ["1", "2", "3"])
        wait("told about the events") { true }
        pane.maxEvents = 2
        XCTAssertEqual(pane.events.map(\.arguments), ["2", "3"])
        pane.clearEvents()
        XCTAssertTrue(pane.events.isEmpty)
    }

    func testAMistakeKeepsTheLastWorkingDocument() throws {
        open()
        let preview = try XCTUnwrap(pane.preview)
        update("VStack {")
        XCTAssertNotNil(pane.error)
        XCTAssertTrue(pane.preview === preview)
        XCTAssertEqual(pane.source, Self.counter)
        update("Text(\"Fixed\").id(\"fixed\")")
        XCTAssertNil(pane.error)
        XCTAssertTrue(pane.preview === preview)
        XCTAssertTrue(pane.treeRows.contains { $0.identifier == "fixed" })
    }

    func testOnlyTheLastOfSeveralEditsIsShown() {
        open()
        pane.update(source: "Text(\"One\").id(\"one\")")
        pane.update(source: "Text(\"Two\").id(\"two\")")
        wait("compiled") { true }
        XCTAssertEqual(pane.source, "Text(\"Two\").id(\"two\")")
        XCTAssertFalse(pane.treeRows.contains { $0.identifier == "one" })
    }

    func testValidationBeforeAndAfterTheDocumentIsShown() {
        open { $0.validate = { _ in "not allowed" } }
        XCTAssertEqual(pane.error, "not allowed")
        XCTAssertNotNil(pane.preview)
        pane.release()
        open {
            $0.validate = { _ in "not allowed" }
            $0.validatesBeforePreview = true
        }
        XCTAssertEqual(pane.error, "not allowed")
        XCTAssertNil(pane.preview)
    }

    func testADocumentWaitsForConsentAndRunsAfterTheReview() throws {
        var approve: (() -> Void)?
        var isAllowed = false
        LoomEditorConsent.installed = LoomEditorConsent(
            check: { subject, _, _ in
                XCTAssertEqual(subject.configuration.title, "Preview")
                return isAllowed ? .allowed : .blocked(title: "Asks for the network", detail: "one host")
            },
            review: { _, _, _, done in approve = done })
        open()
        XCTAssertNil(pane.preview)
        XCTAssertEqual(pane.blocked?.title, "Asks for the network")
        let gate = try XCTUnwrap(pane.consentGate)
        XCTAssertEqual(gate.runtime.value(of: "detail"), .string("one host"))
        gate.onEmit?("review", [])
        try XCTUnwrap(approve)()
        XCTAssertNotNil(pane.preview)
        XCTAssertNil(pane.blocked)
        XCTAssertNil(pane.consentGate)
        LoomPreviewPane.recheckConsent()
        XCTAssertNil(pane.preview)
        XCTAssertNotNil(pane.blocked)
        isAllowed = true
        LoomPreviewPane.recheckConsent()
        XCTAssertNotNil(pane.preview)
        XCTAssertNil(pane.blocked)
    }

    func testACompilerOfTheHostIsUsedInsteadOfTheInstalledOne() {
        open { $0.isolatedCompiler = { _ in try LoomCompiler.compile("Text(\"Host\").id(\"host\")") } }
        XCTAssertTrue(pane.treeRows.contains { $0.identifier == "host" })
    }

    func testTheDocumentFollowsTheSizeOfThePane() {
        open()
        pane.frame.size = CGSize(width: 300, height: 80)
#if !LOOM_PORTABLE
        pane.layoutSubtreeIfNeeded()
#endif
        XCTAssertEqual(pane.preview?.frame, CGRect(x: 0, y: 0, width: 300, height: 120))
    }

    func testConfigureStartsAnotherDocumentAndReleaseStopsIt() throws {
        open()
        _ = pane.preview?.runtime.handle("poke")
        let first = try XCTUnwrap(pane.preview)
        var next = pane.configuration
        next.source = "state name = \"Ada\"\nText(name)"
        pane.configure(next)
        wait("compiled") { true }
        XCTAssertFalse(pane.preview === first)
        XCTAssertNil(first.superview)
        XCTAssertTrue(pane.events.isEmpty)
        XCTAssertEqual(pane.stateSlots.map(\.name), ["name"])
        let second = try XCTUnwrap(pane.preview)
        pane.update(source: "Text(\"late\")")
        pane.release()
        XCTAssertNil(pane.preview)
        XCTAssertTrue(pane.stateSlots.isEmpty)
        XCTAssertNil(second.superview)
    }

    func testAPaneThatIsLetGoIsFreed() {
        weak var released: LoomPreviewPane?
        autoreleasepool {
            open()
            released = pane
            pane.release()
            pane = nil
        }
        XCTAssertNil(released)
        XCTAssertTrue(LoomPreviewPane.livePanes.isEmpty)
    }
}
