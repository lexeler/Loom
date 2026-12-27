import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

final class NativeParagraphTapTests: OneWindowTestCase {
    private func makeView(selectable: Bool = false) throws -> LoomView {
        let view = try loomView("""
        state taps = 0
        state links = 0
        VStack(spacing: 0, alignment: .leading) {
            ZStack(alignment: .topLeading) {
                Text("Plain words then [a link](https://telegram.org)").markdown()\(selectable ? ".selectable()" : "").onLink { links = links + 1 }.id("text")
            }
            .frame(width: 300, height: 40)
            .onTap { taps = taps + 1 }
            .id("box")
            Text("Outside").frame(width: 300, height: 30).id("outside")
        }
        """, width: 320, height: 100, encoded: true)
        let window = makeWindow(view)
        self.window = window
        view.nativeParagraphText = LoomCoreTextBackend.Label(input: NSAttributedString(string: "Plain words then a link"))
        view.updateNow()
        return view
    }

    func testPlainClicksOnNativeParagraphTextReachTheTappableContainerAndLinkClicksDoNot() throws {
        let view = try makeView()
        let text = try XCTUnwrap(view.element(id: "text"))
        let frame = view.rect(of: text)
        click(view, CGPoint(x: frame.minX + 6, y: frame.midY))
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "links"), .int(0))

        let font = NSFont.systemFont(ofSize: 13)
        let plain = NSAttributedString(string: "Plain words then ", attributes: [.font: font]).size().width
        let linkPoint = CGPoint(x: frame.minX + plain + 12, y: frame.midY)
        XCTAssertNotNil(view.nativeParagraphLink(at: linkPoint))
        click(view, linkPoint)
        XCTAssertEqual(view.runtime.value(of: "links"), .int(1))
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(1))
    }

    func testReturningASelectionDragToItsLinkDoesNotOpenIt() throws {
        let view = try makeView(selectable: true)
        let element = try XCTUnwrap(view.element(id: "text"))
        let frame = view.rect(of: element)
        let plain = NSAttributedString(string: "Plain words then ", attributes: [.font: NSFont.systemFont(ofSize: 13)]).size().width
        let start = CGPoint(x: frame.minX + plain + 12, y: frame.midY)
        XCTAssertNotNil(view.nativeParagraphLink(at: start))
        view.mouseDown(with: event(view, .leftMouseDown, start))
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: frame.minX + 6, y: start.y)))
        XCTAssertNotNil(view.selectedText)
        view.mouseDragged(with: event(view, .leftMouseDragged, start))
        view.mouseUp(with: event(view, .leftMouseUp, start))
        XCTAssertNil(view.selectedText)
        XCTAssertEqual(view.runtime.value(of: "links"), .int(0))
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(0))
        click(view, start)
        XCTAssertEqual(view.runtime.value(of: "links"), .int(1))
    }

    func testNativeParagraphClicksOutsideTappableViewsStayInert() throws {
        let view = try makeView()
        let outside = try XCTUnwrap(view.element(id: "outside"))
        let frame = view.rect(of: outside)
        click(view, CGPoint(x: frame.midX, y: frame.midY))
        XCTAssertEqual(view.runtime.value(of: "taps"), .int(0))
        XCTAssertNil(view.window?.firstResponder === view ? view : nil)
    }
}
