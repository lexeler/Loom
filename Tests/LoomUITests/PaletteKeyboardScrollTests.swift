import AppKit
import LoomUI
import XCTest
@testable import LoomTools

final class PaletteKeyboardScrollTests: XCTestCase {
    func testWrappedSelectionBecomesVisibleAndIsPicked() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
        let palette = EditorPalettePanel()
        let entries = (0..<80).map { EditorPaletteEntry(id: "command-\($0)", title: "Command \($0)") }
        var picked: EditorPaletteEntry?
        palette.show(placeholder: "Search", emptyTitle: "No matches", entries: entries, parent: window) { picked = $0 }
        defer { palette.hide() }
        let panel = try XCTUnwrap(window.childWindows?.first)
        panel.contentView?.layoutSubtreeIfNeeded()
        func findList(in view: NSView) -> LoomView? {
            if let host = view as? LoomChromeHostView { return host.loomView }
            return view.subviews.lazy.compactMap { findList(in: $0) }.first
        }
        let list = try XCTUnwrap(findList(in: XCTUnwrap(panel.contentView)))
        for (delta, index) in [(-1, 79), (1, 0)] {
            palette.move(delta)
            awaitMain()
            let row = try XCTUnwrap(list.element(id: "pal.\(index)"))
            let frame = list.absoluteFrame(row)
            XCTAssertEqual(palette.selectedIndex, index)
            XCTAssertGreaterThanOrEqual(frame.minY, list.bounds.minY)
            XCTAssertLessThanOrEqual(frame.maxY, list.bounds.maxY)
        }
        XCTAssertEqual(palette.confirmSelection(), entries[0])
        XCTAssertEqual(picked, entries[0])
    }
}
