#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableTextEditorScrollTests: XCTestCase {
    private let window = LoomViewWindow(size: CGSize(width: 300, height: 300))
    private let scroll = ScrollView(frame: CGRect(x: 20, y: 80, width: 200, height: 60))
    private let document = LoomHostView(frame: CGRect(x: 0, y: 0, width: 200, height: 60))
    private var view: LoomView!
    private var editor: LoomTypesetEditor!

    override func setUpWithError() throws {
        window.root.addSubview(scroll)
        scroll.documentView = document
        view = LoomView(document: try LoomCompiler.compile("Rect().fillWidth().fillHeight()"), frame: document.bounds, trust: .app)
        document.addSubview(view)
        editor = LoomTypesetEditor()
        editor.caretBlinkInterval = 0
        editor.onTextChange = { [unowned self] in
            let size = CGSize(width: 200, height: max(60, editor.contentSize.height))
            document.setFrameSize(size)
            view.setFrameSize(size)
        }
        editor.attach(to: view)
        window.makeFirstResponder(view)
    }

    override func tearDown() { editor.detach() }

    private func type(_ text: String) { editor.insert(text, replacing: NSRange(location: NSNotFound, length: 0)) }

    private func lines(_ word: String = "line") -> String { (1 ... 20).map { "\(word) \($0)" }.joined(separator: "\n") }

    private var end: Int { editor.string.utf16.count }

    private func shows(_ index: Int) -> Bool { scroll.bounds.insetBy(dx: -1, dy: -1).contains(view.convert(editor.caretRect(at: index), to: scroll)) }

    private func key(_ name: String, _ modifiers: LoomModifierFlags = []) {
        let event = InputEventStub()
        (event.eventKind, event.eventModifiers, event.keyCode, event.eventWindow) = (.keyDown, modifiers, LoomKeyNames.code(of: name) ?? 0, window)
        XCTAssertTrue(window.send(event))
    }

    private func pointer(_ kind: LoomEventKind, atHeight y: CGFloat) {
        let event = InputEventStub()
        (event.eventKind, event.clickCount, event.eventWindow) = (kind, 1, window)
        event.locationInWindow = scroll.convert(CGPoint(x: 150, y: y), to: nil)
        XCTAssertTrue(window.send(event))
    }

    private func wait(for condition: () -> Bool) {
        let limit = Date().addingTimeInterval(5)
        while !condition(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    func testTheViewFollowsTheCaret() {
        type(lines())
        XCTAssertEqual(scroll.offset.y, document.frame.height - 60, accuracy: 4)
        XCTAssertTrue(shows(end))
        key("home", .command)
        XCTAssertTrue(shows(0))
        for _ in 1 ..< 20 {
            key("down")
            XCTAssertTrue(shows(editor.selection.location))
        }
        XCTAssertGreaterThan(scroll.offset.y, 100)
        editor.select(NSRange(location: 0, length: 0))
        XCTAssertTrue(shows(0))
        key("end", [.command, .shift])
        XCTAssertTrue(shows(end))
        type("\nnew")
        type("\n")
        XCTAssertTrue(shows(end))
    }

    func testASelectionDraggedPastAnEdgeScrollsUntilItsEnd() {
        type(lines())
        editor.select(NSRange(location: 0, length: 0))
        XCTAssertEqual(scroll.offset.y, 0, accuracy: 4)
        pointer(.primaryDown, atHeight: 8)
        pointer(.primaryDragged, atHeight: 90)
        XCTAssertGreaterThan(scroll.offset.y, 0)
        let first = scroll.offset.y
        wait { NSMaxRange(editor.selection) == end }
        XCTAssertEqual(NSMaxRange(editor.selection), end)
        XCTAssertLessThan(editor.selection.location, 10)
        XCTAssertGreaterThan(scroll.offset.y, first)
        XCTAssertTrue(shows(end))
        pointer(.primaryDragged, atHeight: -30)
        wait { scroll.offset.y == 0 }
        XCTAssertEqual(scroll.offset.y, 0)
        XCTAssertLessThan(NSMaxRange(editor.selection), 10)
        pointer(.primaryDragged, atHeight: 90)
        pointer(.primaryUp, atHeight: 90)
        let released = scroll.offset.y
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(scroll.offset.y, released)
    }

    func testAViewScrolledByHandStaysWhileTheCaretStands() {
        type(lines())
        scroll.offset.y = 0
        editor.caretColor = .white
        editor.layout()
        view.setFrameSize(CGSize(width: 190, height: document.frame.height))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(scroll.offset.y, 0)
        key("left")
        XCTAssertTrue(shows(end - 1))
    }

    func testAnEditorWithoutTheKeyboardLeavesTheViewAlone() {
        type(lines())
        window.makeFirstResponder(nil)
        scroll.offset.y = 0
        editor.select(NSRange(location: end, length: 0))
        XCTAssertEqual(scroll.offset.y, 0)
    }

    func testOnlyTheNearestScrollViewFollows() {
        let outer = ScrollView(frame: CGRect(x: 0, y: 0, width: 280, height: 180))
        let page = LoomHostView(frame: CGRect(x: 0, y: 0, width: 280, height: 600))
        window.root.addSubview(outer)
        outer.documentView = page
        page.addSubview(scroll)
        window.makeFirstResponder(view)
        type(lines())
        XCTAssertTrue(shows(end))
        XCTAssertGreaterThan(scroll.offset.y, 100)
        XCTAssertEqual(outer.offset, .zero)
    }

    func testRightToLeftLinesAreFollowedToo() {
        editor.alignsParagraphsByWritingDirection = true
        editor.interfaceRightToLeft = true
        type(lines("שורה"))
        XCTAssertTrue(shows(end))
        key("home", .command)
        XCTAssertTrue(shows(0))
    }

    func testAnEditorOutsideAScrollViewStaysWhereItIs() {
        window.root.addSubview(view)
        view.frame = CGRect(x: 20, y: 10, width: 200, height: 60)
        editor.onTextChange = nil
        window.makeFirstResponder(view)
        type(lines())
        for (kind, y) in [(LoomEventKind.primaryDown, 5.0), (.primaryDragged, 90), (.primaryUp, 90)] {
            let event = InputEventStub()
            (event.eventKind, event.clickCount, event.eventWindow) = (kind, 1, window)
            event.locationInWindow = view.convert(CGPoint(x: 10, y: y), to: nil)
            XCTAssertTrue(window.send(event))
        }
        XCTAssertGreaterThan(editor.selection.length, 0)
        XCTAssertEqual(view.frame, CGRect(x: 20, y: 10, width: 200, height: 60))
    }
}
#endif
