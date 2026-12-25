import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class PressGestureTests: XCTestCase {
    var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
    }

    private func makeView() throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile("""
        state downs = 0
        state ups = 0
        state lastX = -1.0
        state lastY = -1.0
        state taps = 0
        state drags = 0
        state longs = 0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50)
                .onPress {
                    if pressed { downs += 1 } else { ups += 1 }
                    lastX = x
                    lastY = y
                }
                .onTap { taps += 1 }
                .onDrag { drags += 1 }
                .onLongPress { longs += 1 }
                .id("target")
            Rect().frame(width: 80, height: 60).margin(leading: 250, top: 50).onTap { taps += 10 }.id("plain")
        }
        """).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func event(_ view: LoomView, _ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func value(_ view: LoomView, _ name: String) -> Double {
        view.runtime.value(of: name)?.asDouble ?? -1
    }

    func testAStationaryClickPressesThenReleasesAndStillTaps() throws {
        let view = try makeView()
        let p = CGPoint(x: 130, y: 70)
        view.mouseDown(with: event(view, .leftMouseDown, p))
        XCTAssertEqual(value(view, "downs"), 1)
        XCTAssertEqual(value(view, "ups"), 0)
        XCTAssertEqual(value(view, "lastX"), 30)
        XCTAssertEqual(value(view, "lastY"), 20)
        view.mouseUp(with: event(view, .leftMouseUp, p))
        XCTAssertEqual(value(view, "ups"), 1)
        XCTAssertEqual(value(view, "taps"), 1)
        XCTAssertEqual(value(view, "drags"), 0)
    }

    private func press(_ control: String, under cover: String, x: CGFloat, inScroll: Bool = false) throws -> (view: LoomView, isFocused: Bool) {
        let stack = """
        ZStack {
            \(control).frame(width: 200, height: 100)
            Rect().fill("#336699").frame(width: 200, height: 100).onTap { taps += 1 }\(cover)
        }
        """
        let view = LoomView(document: try LoomCompiler.compile("""
        state text = ""
        state taps = 0
        state changes = 0
        \(inScroll ? "ScrollView { \(stack) }" : stack)
        """), frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: view.frame)
        window.contentView = content
        content.addSubview(view)
        windows.append(window)
        view.updateNow()
        let p = CGPoint(x: x, y: 50)
        XCTAssertTrue(content.hitTest(view.convert(p, to: content)) === view, control)
        view.mouseDown(with: event(view, .leftMouseDown, p))
        view.mouseUp(with: event(view, .leftMouseUp, p))
        return (view, window.firstResponder !== view && window.firstResponder !== window)
    }

    func testAViewAboveNativesTakesThePressFromTheControlUnderIt() throws {
        let controls: [(source: String, x: CGFloat)] = [
            ("SearchField(\"Find\", text: $text)", 60), ("TokenField(\"To\", text: $text, tokens: [])", 60), ("ColorPicker(color: \"#ff0000\").onChange { changes += 1 }", 60),
            ("TimePicker(time: [\"hours\": 9, \"minutes\": 5])", 160), ("CodeField(count: 2)", 60), ("KeyEntry(text: \"12\", selection: [0, 0]).onChange { changes += 1 }", 60), ("TextField(\"Name\", text: $text)", 60),
        ]
        for (control, x) in controls {
            let (view, isFocused) = try press(control, under: ".aboveNatives()", x: x)
            XCTAssertEqual(value(view, "taps"), 1, control)
            XCTAssertEqual(value(view, "changes"), 0, control)
            XCTAssertFalse(isFocused, control)
        }
    }

    func testAViewThatIsNotRaisedLeavesThePressToTheControlUnderIt() throws {
        let controls: [(source: String, x: CGFloat)] = [("ColorPicker(color: \"#ff0000\").onChange { changes += 1 }", 60), ("TimePicker(time: [\"hours\": 9, \"minutes\": 5])", 160)]
        for (cover, inScroll) in [("", false), (".aboveNatives().hitThrough()", false), (".aboveNatives()", true)] {
            for (control, x) in controls {
                let (view, isFocused) = try press(control, under: cover, x: x, inScroll: inScroll)
                XCTAssertEqual(value(view, "taps"), 0, control + cover)
                XCTAssertTrue(isFocused || value(view, "changes") > 0, control + cover)
            }
            let (view, _) = try press("TokenField(\"To\", text: $text, tokens: [])", under: cover, x: 60, inScroll: inScroll)
            XCTAssertEqual(value(view, "taps"), 0, cover)
        }
    }

    func testALabelInAViewAboveNativesLeavesThePressToItsOwnControl() throws {
        for (control, x) in [("ColorPicker(color: \"#ff0000\").onChange { changes += 1 }", 60), ("TimePicker(time: [\"hours\": 9, \"minutes\": 5])", 160)] as [(String, CGFloat)] {
            let panel = "ZStack { \(control).frame(width: 200, height: 100); Text(\"Label\").frame(width: 200, height: 100) }.background(\"#336699\").aboveNatives()"
            let (view, isFocused) = try press(panel, under: ".hitThrough()", x: x)
            XCTAssertEqual(value(view, "taps"), 0, control)
            XCTAssertTrue(isFocused || value(view, "changes") > 0, control)
        }
    }

    func testTheReleaseStillArrivesAfterADragAndOutsideTheView() throws {
        let view = try makeView()
        view.mouseDown(with: event(view, .leftMouseDown, CGPoint(x: 130, y: 70)))
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: 330, y: 200)))
        XCTAssertEqual(value(view, "drags"), 1)
        XCTAssertEqual(value(view, "ups"), 0)
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: 330, y: 200)))
        XCTAssertEqual(value(view, "ups"), 1)
        XCTAssertEqual(value(view, "drags"), 2)
        XCTAssertEqual(value(view, "taps"), 0)
        XCTAssertEqual(value(view, "lastX"), 230)
    }

    func testAControlClickOpensNoPressAndDocumentsWithoutOnPressSkipTheHitTest() throws {
        let view = try makeView()
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(CGPoint(x: 130, y: 70), to: nil), modifierFlags: [.control], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        view.mouseDown(with: down)
        XCTAssertEqual(value(view, "downs"), 0)
        let plain = LoomView(document: try Document(data: LoomCompiler.compile("Rect().frame(width: 10, height: 10).onTap { }").encoded()), frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        plain.updateNow()
        XCTAssertFalse(plain.runtime.pressHandlers)
        plain.pressBegin(at: CGPoint(x: 5, y: 5))
        XCTAssertNil(plain.gestures.press)
    }

    func testViewsWithoutTheHandlerAreNotPressed() throws {
        let view = try makeView()
        let p = CGPoint(x: 270, y: 70)
        view.mouseDown(with: event(view, .leftMouseDown, p))
        view.mouseUp(with: event(view, .leftMouseUp, p))
        XCTAssertEqual(value(view, "downs"), 0)
        XCTAssertEqual(value(view, "ups"), 0)
        XCTAssertEqual(value(view, "taps"), 10)
    }

    func testAnUnfinishedPressEndsWhenAnotherBeginsOrTheViewLeavesTheWindow() throws {
        let view = try makeView()
        let p = CGPoint(x: 130, y: 70)
        view.mouseDown(with: event(view, .leftMouseDown, p))
        view.mouseDown(with: event(view, .leftMouseDown, p))
        XCTAssertEqual(value(view, "downs"), 2)
        XCTAssertEqual(value(view, "ups"), 1)
        let window = try XCTUnwrap(view.window)
        window.contentView = nil
        XCTAssertEqual(value(view, "ups"), 2)
        XCTAssertEqual(value(view, "lastX"), 30)
        XCTAssertEqual(value(view, "lastY"), 20)
        window.contentView = view
        view.mouseUp(with: event(view, .leftMouseUp, p))
        XCTAssertEqual(value(view, "ups"), 2)
    }
}
