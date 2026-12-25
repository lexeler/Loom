#if os(Windows)
import CLoomHost
import LoomCompiler
import LoomCore
@testable import LoomDesktop
@testable import LoomRenderer
@_spi(LoomTools) @testable import LoomUI
@testable import LoomTools
import LoomNavigation
import WinSDK
import XCTest

final class WindowsTypingTests: XCTestCase {
    private struct Field: Equatable {
        var text = "", selection = NSRange(location: 0, length: 0), marked: NSRange?

        init(_ text: String, at place: Int, marked: NSRange? = nil) {
            self.text = text
            selection.location = place
            self.marked = marked
        }

        init(_ editor: LoomTypesetEditor) {
            text = editor.string
            selection = editor.selection
            marked = editor.markedRange.location == NSNotFound ? nil : editor.markedRange
        }
    }

    private struct Typist {
        let window: HWND, editor: LoomTypesetEditor

        func onMain<T>(_ body: @escaping () -> T) -> T {
            var value: T?
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.main.async {
                value = body()
                done.signal()
            }
            repeat { loom_host_signal() } while done.wait(timeout: .now() + 0.05) == .timedOut
            return value!
        }

        func draw() {
            onMain { CLoomHost.loom_host_redraw() }
            SendMessageW(window, UINT(WM_PAINT), 0, 0)
        }

        func waits(for condition: () -> Bool) -> Bool {
            for _ in 0 ..< 100 {
                if condition() { return true }
                draw()
                Thread.sleep(forTimeInterval: 0.02)
            }
            return condition()
        }

        func reaches(_ expected: Field) -> Field {
            _ = waits { onMain { Field(editor) } == expected }
            return onMain { Field(editor) }
        }

        func type(_ text: String) {
            onMain { for unit in text.utf16 { PostMessageW(window, UINT(WM_CHAR), WPARAM(unit), 1) } }
        }

        func press(_ key: Int32) {
            let scan = Int(MapVirtualKeyW(UINT(key), UINT(MAPVK_VK_TO_VSC))) << 16 | 1
            onMain {
                PostMessageW(window, UINT(WM_KEYDOWN), WPARAM(key), LPARAM(scan))
                PostMessageW(window, UINT(WM_KEYUP), WPARAM(key), LPARAM(scan | 0xC000_0000))
            }
        }

        func click(_ x: Int, _ y: Int, scale: CGFloat) {
            let place = LPARAM(Int(CGFloat(y) * scale) << 16 | Int(CGFloat(x) * scale))
            PostMessageW(window, UINT(WM_LBUTTONDOWN), WPARAM(MK_LBUTTON), place)
            PostMessageW(window, UINT(WM_LBUTTONUP), 0, place)
        }

        func input<T>(_ body: @escaping (HIMC) -> T) -> T? {
            onMain {
                guard let context = ImmGetContext(window) else { return nil }
                defer { ImmReleaseContext(window, context) }
                return body(context)
            }
        }

        func compose(_ text: String) {
            var units = Array(text.utf16)
            XCTAssertEqual(input { ImmSetOpenStatus($0, true) && ImmSetCompositionStringW($0, DWORD(SCS_SETSTR), &units, DWORD(units.count * 2), nil, 0) }, true, text)
        }

        func complete() { XCTAssertEqual(input { ImmNotifyIME($0, DWORD(NI_COMPOSITIONSTR), DWORD(CPS_COMPLETE), 0) }, true) }

        var candidates: CGPoint? {
            input { context -> CGPoint? in
                var form = CANDIDATEFORM()
                return ImmGetCandidateWindow(context, 0, &form) ? CGPoint(x: Int(form.ptCurrentPos.x), y: Int(form.ptCurrentPos.y)) : nil
            } ?? nil
        }
    }

    func testTheMessagesOfWindowsReachTheField() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_TYPING_SMOKE"] == "1")
        Desktop.installPlatform(followsSystem: false)
        Desktop.followMainQueue()
        DesktopStage.install()
        let title = "Loom typing \(UUID().uuidString)", size = CGSize(width: 480, height: 240)
        let window = LoomViewWindow(size: size)
        let view = LoomView(document: try LoomCompiler.compile("Rect().fill(\"#ffffff\").fillWidth().fillHeight()"), frame: CGRect(origin: .zero, size: size), trust: .app)
        window.root.addSubview(view)
        let stage = try DesktopStage(window, title: title)
        let editor = LoomTypesetEditor(attributes: [.font: LoomFont.systemFont(ofSize: 20)])
        editor.textInset = CGSize(width: 20, height: 20)
        editor.attach(to: view)
        stage.show()
        window.makeFirstResponder(view)
        var finished = false
        Thread.detachNewThread {
            var found: HWND?
            for _ in 0 ..< 100 where found == nil {
                Thread.sleep(forTimeInterval: 0.05)
                found = FindWindowW(nil, Array(title.utf16) + [0])
            }
            guard let found else {
                XCTFail("no window")
                DispatchQueue.main.async { loom_host_quit() }
                return loom_host_signal()
            }
            let typist = Typist(window: found, editor: editor)
            XCTAssertTrue(typist.waits {
                typist.type("a")
                return typist.onMain { !editor.string.isEmpty }
            })
            self.type(typist, in: view, scale: typist.onMain { window.backingScaleFactor }) { place in
                typist.onMain { _ = window.makeFirstResponder(place) }
            }
            finished = true
            typist.onMain { loom_host_quit() }
        }
        XCTAssertTrue(try Desktop.run(stage.screen, Options(["typing.loom"])))
        XCTAssertTrue(finished)
        withExtendedLifetime((stage, editor)) {}
    }

    private func type(_ typist: Typist, in view: LoomView, scale: CGFloat, focus: (LoomView?) -> Void) {
        func check(_ text: String, at place: Int, marked: NSRange? = nil, line: UInt = #line) {
            let expected = Field(text, at: place, marked: marked)
            XCTAssertEqual(typist.reaches(expected), expected, line: line)
        }
        func start(_ text: String) {
            typist.onMain { typist.editor.setAttributedText(NSAttributedString(string: "", attributes: typist.editor.typingAttributes)) }
            typist.type(text)
            check(text, at: text.utf16.count)
        }

        start("x ")
        typist.compose("ni")
        check("x ni", at: 4, marked: NSRange(location: 2, length: 2))
        let caret = typist.onMain { view.convert(typist.editor.caretRect(at: 4), to: nil) }
        let near = caret.insetBy(dx: -3, dy: -3)
        XCTAssertTrue(typist.waits { typist.candidates.map { near.contains(CGPoint(x: $0.x / scale, y: $0.y / scale)) } == true }, "\(String(describing: typist.candidates)) \(caret)")
        typist.compose("你好")
        check("x 你好", at: 4, marked: NSRange(location: 2, length: 2))
        typist.complete()
        check("x 你好", at: 4)

        start("one two three")
        typist.onMain { typist.editor.select(NSRange(location: 4, length: 3)) }
        typist.compose("ni")
        check("one ni three", at: 6, marked: NSRange(location: 4, length: 2))

        start("one two")
        typist.compose("ni")
        check("one twoni", at: 9, marked: NSRange(location: 7, length: 2))
        typist.click(21, 30, scale: scale)
        check("one twoni", at: 0)

        start("one")
        typist.compose("ni")
        check("oneni", at: 5, marked: NSRange(location: 3, length: 2))
        focus(nil)
        check("oneni", at: 5)
        focus(view)
        XCTAssertTrue(typist.waits { typist.input { _ in true } == true })
        typist.type("z")
        check("oneniz", at: 6)

        start("שלום")
        typist.compose("か")
        check("שלוםか", at: 5, marked: NSRange(location: 4, length: 1))
        typist.complete()
        check("שלוםか", at: 5)

        for symbol in ["👍🏽", "👨‍👩‍👧‍👦", "🇺🇦", "é"] {
            start("a" + symbol)
            typist.press(VK_BACK)
            check("a", at: 1)
        }
        typist.press(VK_RETURN)
        check("a\n", at: 2)
    }
}
#endif
