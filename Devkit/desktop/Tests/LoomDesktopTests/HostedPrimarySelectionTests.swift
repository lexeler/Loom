#if LOOM_PORTABLE
@testable import LoomDesktop
import LoomCompiler
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class HostedPrimarySelectionTests: XCTestCase {
    private let size = CGSize(width: 400, height: 300)
    private let offer = Screen.offerSelection, paste = Screen.pasteSelection
    private var window: LoomViewWindow!
    private var stage: DesktopStage!
    private var page: LoomView!
    private var view: LoomView!
    private var editor: LoomTypesetEditor!
    private var offered: [String] = []
    private var pastes = 0

    override func setUpWithError() throws {
        prepareDesktopText()
        DesktopStage.install()
        Screen.offerSelection = { [unowned self] in offered.append($0) }
        Screen.pasteSelection = { [unowned self] in pastes += 1 }
        let source = "state name = \"\"\nTextField(text: $name).fillWidth().frame(height: 40).id(\"field\")"
        page = LoomView(document: try LoomCompiler.compile(source), frame: CGRect(x: 20, y: 10, width: 200, height: 40), trust: .app)
        view = LoomView(document: try LoomCompiler.compile("Rect().fillWidth().fillHeight()"), frame: CGRect(x: 20, y: 100, width: 300, height: 160), trust: .app)
        window = LoomViewWindow(size: size)
        window.root.addSubview(page)
        window.root.addSubview(view)
        stage = try DesktopStage(window, title: "Editor")
        stage.show()
        editor = LoomTypesetEditor()
        editor.caretBlinkInterval = 0
        editor.attach(to: view)
        editor.setAttributedText(NSAttributedString(string: "one two\nthree four", attributes: editor.typingAttributes))
        settle()
    }

    override func tearDown() {
        editor.detach()
        (Screen.offerSelection, Screen.pasteSelection) = (offer, paste)
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        LoomView.makeSurface = nil
        LoomHostMotion.now = { LoomHostClock.now }
        LoomHostMotion.onNeedsFrame = nil
        (window, stage, page, view, editor) = (nil, nil, nil, nil, nil)
    }

    private func settle() {
        for _ in 0..<4 {
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            Desktop.ahead += 0.5
            frame(Float(size.width), Float(size.height), 1, LoomHostClock.now)
        }
    }

    private func point(_ index: Int) -> CGPoint {
        let caret = view.convert(editor.caretRect(at: index), to: nil)
        return CGPoint(x: caret.minX, y: caret.midY)
    }

    private func press(_ start: CGPoint, to end: CGPoint? = nil, button: UInt32 = 0, clicks: UInt32 = 1, modifiers: UInt32 = 0) {
        let end = end ?? start
        mouse(1, Float(start.x), Float(start.y), button, clicks, modifiers)
        if end != start { mouse(0, Float(end.x), Float(end.y), button + 1, 1, modifiers) }
        mouse(2, Float(end.x), Float(end.y), button, clicks, modifiers)
        settle()
    }

    private var session: UInt32 { Screen.nextSession() - 1 }

    private func pasted(_ text: String, session: UInt32? = nil) { XCTAssertTrue(stage.takesText(4, session: session ?? self.session, text: text)) }

    func testAMouseSelectionInAnEditorIsOffered() {
        press(point(4))
        XCTAssertEqual(offered, [])
        press(point(4), to: point(7))
        press(point(9), clicks: 2)
        press(point(4), to: point(13))
        XCTAssertEqual(offered, ["two", "three", "two\nthree"])
        press(point(0))
        press(point(3), modifiers: 1)
        XCTAssertEqual(offered.dropFirst(3), ["one"])
        editor.select(NSRange(location: 0, length: 7))
        settle()
        XCTAssertEqual(offered.count, 4)
    }

    func testAnEditorOffersWhatIsSelectedWhenThePointerLeavesIt() {
        press(point(14), to: CGPoint(x: 390, y: 290))
        XCTAssertEqual(offered, ["four"])
    }

    func testStyledTextIsOfferedAsPlainText() {
        let text = NSMutableAttributedString(string: "plain bold", attributes: editor.typingAttributes)
        text.addAttribute(.font, value: LoomFont.boldSystemFont(ofSize: 15), range: NSRange(location: 6, length: 4))
        var picture = editor.typingAttributes
        picture[.attachment] = LoomTextInlineAttachment(identifier: "smile", size: CGSize(width: 18, height: 18), text: ":)")
        text.append(NSAttributedString(string: "\u{fffc}", attributes: picture))
        editor.setAttributedText(text)
        settle()
        press(point(3), to: point(11))
        XCTAssertEqual(offered, ["in bold:)"])
    }

    func testAMiddleClickPastesIntoAnEditorAtThePointer() {
        press(point(3), button: 2)
        XCTAssertEqual(pastes, 1)
        XCTAssertTrue(stage.isTyping)
        XCTAssertEqual(editor.selection, NSRange(location: 3, length: 0))
        let session = session
        pasted(" and a half", session: session)
        XCTAssertEqual(editor.string, "one and a half two\nthree four")
        press(point(0), to: point(3))
        press(point(24), button: 2)
        pasted(" times", session: session)
        XCTAssertEqual(editor.string, "one and a half two\nthree times four")
        XCTAssertEqual(offered, ["one"])
    }

    func testAMiddleClickMovesTheKeysFromAFieldToTheEditor() {
        XCTAssertTrue(page.focusField(id: "field"))
        settle()
        XCTAssertFalse(stage.isTyping)
        press(point(18), button: 2)
        XCTAssertTrue(stage.isTyping)
        pasted("!")
        XCTAssertEqual(editor.string, "one two\nthree four!")
        XCTAssertEqual(page.runtime.value(of: "name"), .string(""))
    }

    func testAMiddleClickEndsACompositionBeforeItPastes() {
        press(point(18))
        XCTAssertTrue(stage.takesText(1, session: session, text: "ni", selected: 2..<2))
        press(point(0), button: 2)
        pasted("zero ")
        XCTAssertEqual(editor.string, "zero one two\nthree fourni")
        XCTAssertEqual(editor.markedRange.location, NSNotFound)
    }

    func testAMiddleClickLeavesAnEditorThatOnlyShows() {
        editor.isEditable = false
        press(point(3), button: 2)
        XCTAssertFalse(stage.isTyping)
        XCTAssertEqual(pastes, 0)
        press(point(4), to: point(7))
        XCTAssertEqual(offered, ["two"])
    }

    func testAMiddleClickPastesNothingWhereTheSystemHasNoSelection() {
        (Screen.offerSelection, Screen.pasteSelection) = (nil, nil)
        press(point(3), button: 2)
        XCTAssertFalse(stage.isTyping)
        XCTAssertEqual(editor.selection.length, 0)
        press(point(4), to: point(7))
        XCTAssertEqual(editor.selection, NSRange(location: 4, length: 3))
    }

    func testOnlyTheMainButtonPressesAViewAndDragsASelection() {
        var kinds: [LoomEventKind] = []
        view.onHostPrimaryPointer = { event, _ in
            kinds.append(event.eventKind)
            return true
        }
        for button: UInt32 in [2, 3] { press(point(4), to: point(7), button: button) }
        XCTAssertEqual(kinds, [])
        press(point(4), to: point(7))
        XCTAssertEqual(kinds, [.primaryDown, .primaryDragged, .primaryUp])
    }
}
#endif
