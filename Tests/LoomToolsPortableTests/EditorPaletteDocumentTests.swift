import LoomCompiler
import LoomCore
@testable import LoomTools
import XCTest

final class EditorPaletteDocumentTests: XCTestCase {
    func testKeysInTheFieldAndTypingDriveTheModel() throws {
        var palette = EditorPaletteState(), outcomes: [EditorPaletteState.Outcome] = []
        palette.setEntries((0..<2500).map { EditorPaletteEntry(id: "c\($0)", title: "Command \($0)") })
        palette.applyFilter("")
        let view = LoomRuntime(document: try LoomCompiler.compile(EditorChromeDocuments.paletteList, trust: .app), trust: .app), sink = RuntimeSink()
        sink.onEmit = { name, args in outcomes.append(palette.handle(name, args)) }
        view.delegate = sink
        view.set("items", .list(palette.items))
        _ = view.flush()
        for name in ["down", "up", "escape", "tab", "pageDown"] { view.handle("fieldKey", [.string(name), "palette.search", false, []]) }
        XCTAssertEqual(outcomes, [.moved(1), .moved(-1), .close, .pass])
        XCTAssertEqual([palette.handle("confirm", []), palette.handle("pick", [2])], [.confirm, .confirm])
        XCTAssertEqual(palette.selection?.id, "c2")
        XCTAssertEqual(palette.handle("pick", [99]), .none)
        XCTAssertEqual(palette.handle("query", ["command 1"]), .filtered)
        XCTAssertEqual([palette.query, palette.filtered.first?.id], ["command 1", "c1"])
        XCTAssertEqual(palette.items.count, 80)
    }
}
