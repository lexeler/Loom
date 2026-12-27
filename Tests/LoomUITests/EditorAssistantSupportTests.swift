import AppKit
import XCTest
import LoomCompiler
import LoomCore
@testable import LoomUI
@testable import LoomTools

final class EditorAssistantSupportTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        _ = NSApplication.shared
        LoomCompilation.useInProcessCompiler()
    }

    let source = """
    VStack(spacing: 4) {
        Text("Title").id("title")
    }
    """

    func makeEditor(_ configure: (inout LoomEditorConfiguration) -> Void = { _ in }) -> (LoomEditorView, NSWindow) {
        var config = LoomEditorConfiguration(title: "t", source: source, context: LoomUIContext(theme: .light, localize: { $0 }), themes: [("Day", .light), ("Night", .dark)])
        configure(&config)
        let editor = LoomEditorView(config, frame: NSRect(x: 0, y: 0, width: 1300, height: 720))
        let window = makeWindow(editor, style: [.titled])
        return (editor, window)
    }

    func testProgrammaticEditsAreUndoableAndRecompiled() {
        let (editor, window) = makeEditor()
        defer { window.close() }
        let at = (editor.source as NSString).range(of: ".id(\"title\")")
        editor.replaceSource(in: NSRange(location: at.location, length: 0), with: ".color(.accent)")
        XCTAssertTrue(editor.source.contains("Text(\"Title\").color(.accent).id(\"title\")"))
        editor.compile(immediately: true)
        XCTAssertEqual(editor.compilation?.source, editor.source)
        editor.undoManager(for: NSTextView())?.undo()
        XCTAssertEqual(editor.source, source)
    }

    func testAChosenThemeAppliesWhileAScenarioIsSelected() throws {
        let (editor, window) = makeEditor {
            $0.themes = [("Night", .dark), ("Day", .light)]
            $0.scenarioFile = LoomScenarioFile()
        }
        defer { window.close() }
        editor.selectScenario("default")
        editor.selectTheme(0)
        XCTAssertEqual(try XCTUnwrap(editor.preview).theme.isDark, true)
        editor.selectTheme(1)
        XCTAssertEqual(try XCTUnwrap(editor.preview).theme.isDark, false)
    }

    func testToolbarChecksUseTheRequestedCompilation() throws {
        let (editor, window) = makeEditor()
        defer { window.close() }
        let toolbar = try XCTUnwrap(editor.subviews.compactMap { ($0 as? LoomChromeHostView)?.loomView }
            .first { $0.runtime.value(of: "buildState") != nil })
        editor.config.isolatedCompiler = { try LoomCompiler.compile($0) }
        for action in ["test", "build"] {
            for valid in [false, true] {
                let done = expectation(description: action)
                editor.onCompilation = { _ in done.fulfill() }
                editor.setSource(valid ? source : "Txt(\"x\")")
                XCTAssertTrue(editor.runCommand("action." + action))
                XCTAssertEqual(toolbar.runtime.value(of: action + "State"), .string("running"))
                if action == "test" { XCTAssertTrue(editor.testResults.isEmpty) }
                wait(for: [done], timeout: 5)
                XCTAssertEqual(toolbar.runtime.value(of: action + "State"), .string(valid ? "passed" : "failed"))
                if action == "test" { XCTAssertEqual(editor.testResults.map(\.passed), valid ? [true, true, true] : [false]) }
            }
        }
    }

    func testEditingDuringATestDoesNotReportResultsForEitherRevision() {
        let (editor, window) = makeEditor()
        defer { window.close() }
        editor.config.isolatedCompiler = { try LoomCompiler.compile($0) }
        editor.runTests()
        let done = expectation(description: "Updated preview")
        editor.onCompilation = { _ in done.fulfill() }
        editor.setSource("Text(\"New draft\")")
        wait(for: [done], timeout: 5)
        XCTAssertEqual(editor.compilation?.source, editor.source)
        XCTAssertTrue(editor.testResults.isEmpty)
    }

    func testRunningSiblingTestsUsesTheEditorText() throws {
        let directory = try temporaryFolder()
        let screen = directory.appendingPathComponent("screen.loom")
        try source.write(to: screen, atomically: true, encoding: .utf8)
        try #"test "title" { expect(element("title").text == "Title") }"#
            .write(to: directory.appendingPathComponent("screen.test.loom"), atomically: true, encoding: .utf8)
        let (editor, window) = makeEditor { $0.sourceID = screen.path }
        defer { window.close() }
        editor.runTests()
        XCTAssertEqual(editor.testResults.map(\.passed), [true])
        for draft in [source.replacingOccurrences(of: "\"Title\"", with: "\"Draft\""), "Txt(\"x\")"] {
            editor.setSource(draft)
            editor.runTests()
            XCTAssertEqual(editor.testResults.map(\.passed), [false], draft)
        }
    }

    func testDiagnosticsAreStructured() {
        let (editor, window) = makeEditor()
        defer { window.close() }
        editor.setSource("VStack {\n    Txt(\"x\")\n}")
        editor.compile(immediately: true)
        let errors = editor.compileDiagnostics.filter(\.isError)
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors.first?.line, 2)
        XCTAssertNotEqual(editor.compilation?.source, editor.source)
    }

    func testPlainFilesShowTheirLengthAndAreNotCompiled() {
        let (editor, window) = makeEditor {
            $0.source = "{}"
            $0.compilesSource = false
        }
        defer { window.close() }
        XCTAssertNil(editor.preview)
        XCTAssertEqual(editor.statusText, "✓ 2 characters")
        editor.runTests()
        XCTAssertEqual(editor.testResults.map(\.passed), [false])
    }

    func testStrictValidationPreventsRendering() {
        for (problem, shown) in [("Preview denied", false), (nil, true)] as [(String?, Bool)] {
            let (editor, window) = makeEditor {
                $0.validatesBeforePreview = true
                $0.validate = { _ in problem }
            }
            defer { window.close() }
            XCTAssertEqual(editor.preview != nil, shown)
            XCTAssertEqual(editor.compileDiagnostics.first?.message, problem)
        }
    }
}
