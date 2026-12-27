import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class ToolPaneDocumentTests: XCTestCase {
    func testEveryControlDrivesTheModelAndTheValuesStay() throws {
        var pane = ToolPaneState(), pressed: [Int] = []
        pane.reset(help: "Help")
        let check = ToolPaneControl(.check, "Keys") { pressed.append($0) }, field = ToolPaneControl(.field, "Key"), menu = ToolPaneControl(.menu, "Scale") { pressed.append($0) }
        menu.choices = ["Display", "2×"]
        pane.controls = [check, field, menu]
        let view = LoomRuntime(document: try LoomCompiler.compile(EditorChromeDocuments.toolPane, trust: .app), trust: .app), sink = RuntimeSink()
        var emitted: [String] = []
        sink.onEmit = { name, args in emitted.append(name); pane.handle(name, args) }
        view.delegate = sink
        func button(_ id: String) -> Element? {
            for (name, value) in pane.values { view.set(name, value) }
            _ = view.flush()
            return LoomInputLookup.element(id: id, in: view.root)
        }
        func tap(_ id: String) throws {
            let element = button(id)
            view.perform(action: try XCTUnwrap(element?.style.onTap), on: element)
        }
        XCTAssertNil(button("tool.copy"))
        try tap("tool.0")
        pane.handle("input", [1, "count"])
        pane.handle("choose", [2, 1])
        pane.handle("choose", [2, 9])
        XCTAssertEqual(pressed, [1, 1])
        XCTAssertEqual([field.stringValue, menu.titleOfSelectedItem, Dictionary(uniqueKeysWithValues: pane.values)["first"]?.asString], ["count", "2×", "count"])
        pane.text = (1...10_000).map(String.init).joined(separator: "\n")
        let parts = Dictionary(uniqueKeysWithValues: pane.values)["parts"]?.asList ?? []
        XCTAssertEqual(parts.count, 100)
        XCTAssertEqual(parts.compactMap(\.asString).joined(separator: "\n"), pane.text)
        try tap("tool.copy")
        XCTAssertEqual(emitted.last, "copy")
        for dark in [false, true] {
            let colors = EditorDesignPalette.chromeColors(dark: dark)
            XCTAssertEqual(colors["text"], EditorDesignPalette.text(dark: dark))
            XCTAssertEqual(colors["editorBg"], EditorDesignPalette.editorBackground(dark: dark))
        }
    }
}
