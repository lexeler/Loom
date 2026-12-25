#if LOOM_PORTABLE
@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import LoomNavigation
@_spi(LoomTools) import LoomUI
import XCTest

final class TypedLetterTests: XCTestCase {
    private final class Sheet: LoomHostView, PaintedPane {
        let picture: UInt32? = nil
        let cursor: UInt32 = 0
        let text: PaneText? = PaneText(caret: .zero, fontSize: 13, ink: Ink(rgb: 0), paper: Ink(rgb: 0xffffff), isSecret: false, composed: "")
        var edits: [PaneEdit] = []
        func edit(_ change: PaneEdit) { edits.append(change) }
        func place(_: CGRect, clip _: CGRect, in _: UInt32) {}
        func unplace() {}
        func takeFocus(step _: Int32) {}
        func focusChanged(_: Bool) {}
        func mouse(_: UInt32, at _: CGPoint, button _: UInt32, clicks _: UInt32, modifiers _: UInt32) {}
        func scroll(at _: CGPoint, dx _: Double, dy _: Double, modifiers _: UInt32) {}
    }

    private let size = CGSize(width: 200, height: 200)
    private var window: LoomViewWindow!
    private var stage: DesktopStage!
    private var view: LoomView!
    private var heard: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        prepareDesktopText()
        DesktopStage.install()
        Screen.isWindowActive = { true }
        window = LoomViewWindow(size: size)
        stage = try DesktopStage(window, title: "Chats")
        stage.show()
        view = try page("state query = \"\"\nSearchField(text: $query).fillWidth().frame(height: 40).id(\"search\")", at: 0)
    }

    override func tearDown() {
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        LoomView.makeSurface = nil
        LoomHostMotion.now = { LoomHostClock.now }
        LoomHostMotion.onNeedsFrame = nil
        Screen.isWindowActive = loom_host_active
        (window, stage, view, heard) = (nil, nil, nil, [])
        super.tearDown()
    }

    private func page(_ source: String, at y: CGFloat) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: y, width: 200, height: 100), trust: .app)
        window.root.addSubview(view)
        view.updateNow()
        draw()
        return view
    }

    private func draw() {
        for _ in 0..<2 {
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            Desktop.ahead += 0.5
            frame(Float(size.width), Float(size.height), 1, LoomHostClock.now)
        }
    }

    private func onLetter(_ result: KeyHandlerResult = .invokeNext, _ action: @escaping () -> Void) {
        window.router.setKey(LoomWindowRouter.anyKey, with: self, priority: .supreme) { [unowned self] event in
            heard.append(event.characters ?? "")
            action()
            return result
        }
    }

    private func onLetterSearch(_ result: KeyHandlerResult = .invokeNext) {
        onLetter(result) { [unowned self] in XCTAssertTrue(view.focusField(id: "search")) }
    }

    private func searchInput() -> LoomFocusTarget? {
        XCTAssertTrue(view.focusField(id: "search"))
        defer { leaveTheField() }
        return window.focusTarget
    }

    private func leaveTheField() {
        window.makeFirstResponder(nil)
        (view.surface as? Screen)?.unfocus()
        draw()
    }

    private func type(_ text: String) { text.forEach { typeText(0, session: 0, text: String($0)) } }
    private var query: String? { view.runtime.value(of: "query")?.asString }

    func testALetterThatOpensASearchStandsInIt() {
        onLetterSearch()
        type("l")
        XCTAssertEqual(query, "l")
        draw()
        XCTAssertTrue(stage.screen.editing)
        XCTAssertEqual(query, "l")
        XCTAssertEqual(heard, ["l"])
    }

    func testLettersTypedBeforeTheNextFrameAllArriveInOrder() {
        onLetterSearch()
        type("Lab 2")
        XCTAssertEqual(query, "Lab 2")
        XCTAssertEqual(heard, ["L"])
    }

    func testLettersOfEveryAlphabetReachTheKeysOfTheWindow() {
        onLetterSearch()
        for letter in ["п", "é", "ł", "ش", "語"] {
            view.runtime.set("query", .string(""))
            leaveTheField()
            type(letter)
            XCTAssertEqual(query, letter)
        }
        XCTAssertEqual(heard, ["п", "é", "ł", "ش", "語"])
    }

    func testALetterThatAKeyUsesIsNotTyped() {
        onLetterSearch(.invoked)
        type("l")
        XCTAssertEqual(query, "")
        type("a")
        XCTAssertEqual(query, "a")
        XCTAssertEqual(heard, ["l"])
    }

    func testALetterWithoutAFieldIsTypedNowhere() {
        onLetter {}
        type("l🙂")
        draw()
        XCTAssertEqual(query, "")
        XCTAssertFalse(stage.screen.editing)
        XCTAssertEqual(heard, ["l"])
    }

    func testAHeldLetterGoesOnInTheFieldItOpened() {
        onLetterSearch()
        type("l")
        typeText(Screen.repeatedText, session: 0, text: "l")
        XCTAssertEqual(query, "ll")
        XCTAssertEqual(heard, ["l"])
    }

    func testALetterThatOpensAnEditorStandsInIt() throws {
        let editor = LoomTypesetEditor(), message = try page("Rect().fillWidth().fillHeight()", at: 100)
        editor.attach(to: message)
        draw()
        onLetter { [unowned self] in XCTAssertTrue(window.makeFirstResponder(message)) }
        type("Hey")
        XCTAssertEqual(editor.string, "Hey")
        XCTAssertEqual(query, "")
        XCTAssertEqual(heard, ["H"])
    }

    func testALetterThatOpensAPaneOfTheHostGoesThere() {
        let sheet = Sheet(frame: CGRect(x: 0, y: 100, width: 200, height: 100))
        window.root.addSubview(sheet)
        draw()
        onLetter { [unowned self] in XCTAssertTrue(window.makeFirstResponder(sheet)) }
        type("la")
        XCTAssertEqual(sheet.edits, [.insert("l"), .insert("a")])
        XCTAssertEqual(query, "")
    }

    func testALetterReturnsTheKeyboardToTheFieldOfThePage() {
        let field = searchInput()
        window.router.setResponder(with: self, priority: .low, ignoring: LoomWindowRouter.movementKeys) { field }
        type("so")
        XCTAssertEqual(query, "so")
        draw()
        XCTAssertTrue(stage.screen.editing)
    }

    func testAMovementOrAShortcutLeavesTheKeyboardWhereItIs() throws {
        let field = searchInput()
        window.router.setResponder(with: self, priority: .low, ignoring: LoomWindowRouter.movementKeys) { field }
        for (name, modifiers) in [("down", 0), ("escape", 0), ("space", 0), ("f", 2), ("f", 4), ("f", 2 | 16)] as [(String, UInt32)] {
            key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: name))), modifiers)
            XCTAssertNil(window.focusTarget, name)
        }
        draw()
        XCTAssertFalse(stage.screen.editing)
    }

    func testThePageInFrontKeepsLettersFromTheFieldBehindIt() {
        let field = searchInput()
        window.router.setResponder(with: view, priority: .low) { field }
        window.router.setResponder(with: self, priority: .modal) { nil }
        type("so")
        XCTAssertEqual(query, "")
        window.router.removeResponder(of: self)
        type("so")
        XCTAssertEqual(query, "so")
    }

    func testALetterForAnOpenMenuStaysThere() {
        onLetterSearch()
        for kind: UInt32 in 1...2 { mouse(kind, 60, 20, 1, 1, 0) }
        XCTAssertTrue(stage.screen.showsMenu)
        type("z")
        XCTAssertEqual(query, "")
        XCTAssertEqual(heard, [])
    }

    func testAShortcutThatOpensAFieldTypesNothing() throws {
        onLetterSearch()
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "f"))), 2)
        draw()
        XCTAssertTrue(stage.screen.editing)
        XCTAssertEqual(query, "")
        XCTAssertEqual(heard, ["f"])
    }
}
#endif
