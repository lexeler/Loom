@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class EditMenuWordsTests: XCTestCase {
    private static var draws: () -> Void = {}
    private let size = CGSize(width: 900, height: 300)
    private let russian = ["VoiceOver.Common.Undo": "Отменить", "VoiceOver.Common.Redo": "Повторить", "uRl-iY-unG.title": "Вырезать", "x3v-GG-iWU.title": "Копировать", "gVA-U4-sdL.title": "Вставить",
                           "pa3-QI-u2k.title": "Удалить", "Ruw-6m-B2m.title": "Выбрать все", "Text.Context.Copy.Link": "Копировать ссылку"]

    override func setUp() { prepareDesktopText() }

    private func open(_ source: String, _ strings: [String: String]) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], fallback: DefaultEnvironment(strings: strings))
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func field(_ strings: [String: String], _ modifiers: String = "") throws -> (screen: Screen, menu: EditMenu) {
        let screen = try open("state text = \"word\"\nTextField(\"Name\", text: $text)\(modifiers).fillWidth().fillHeight()", strings)
        rightClick(screen, CGPoint(x: 5, y: 150))
        return (screen, try XCTUnwrap(screen.openMenu))
    }

    private func rightClick(_ screen: Screen, _ p: CGPoint) {
        screen.down(p, button: 1, clicks: 1, modifiers: 0)
        screen.up(p, button: 1, clicks: 1, modifiers: 0)
    }

    private func middle(of screen: Screen) throws -> CGPoint {
        let placed = screen.type.placed(screen.runtime.root), rect = try XCTUnwrap(placed.rects(0..<placed.text.utf8.count).first)
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    private func width(_ word: String, on screen: Screen) -> CGFloat { screen.type.line(word, screen.type.palette.face(.init()), .clear).size.width }

    func testTheMenuOfAFieldIsInTheLanguageOfTheApp() throws {
        for modifiers in ["", ".secure()", ".lineLimit(5)"] {
            let (screen, menu) = try field(russian, modifiers), words = ["Отменить", "Повторить", "Вырезать", "Копировать", "Вставить", "Удалить", "Выбрать все"]
            XCTAssertEqual(screen.accessNodes().map(\.label), words, modifiers)
            XCTAssertEqual(menu.rows.map(\.title), words, modifiers)
        }
    }

    func testACommandWithoutATextOfTheAppStaysEnglish() throws {
        XCTAssertEqual(try field(["uRl-iY-unG.title": "Ausschneiden"]).screen.accessNodes().map(\.label), ["Undo", "Redo", "Ausschneiden", "Copy", "Paste", "Delete", "Select All"])
    }

    func testTheCopyMenusAreInTheLanguageOfTheApp() throws {
        let screen = try open("Text(\"[terms](https://example.com/terms)\").markdown().selectable().frame(width: 900, height: 300).onLink { emit(\"link\", url) }", russian)
        rightClick(screen, try middle(of: screen))
        XCTAssertEqual(screen.openMenu?.rows.map(\.command), [.copyLink])
        XCTAssertEqual(screen.openMenu?.copied, "https://example.com/terms")
        XCTAssertEqual(screen.accessNodes().map(\.label), ["Копировать ссылку"])
        let text = try open("Text(\"word\").selectable().frame(width: 900, height: 300)", russian), word = try middle(of: text)
        for clicks in 1...2 { text.down(word, button: 0, clicks: clicks, modifiers: 0) }
        text.up(word, button: 0, clicks: 2, modifiers: 0)
        rightClick(text, word)
        XCTAssertEqual(text.openMenu?.copied, "word")
        XCTAssertEqual(text.accessNodes().map(\.label), ["Копировать"])
    }

    func testTypingFindsACommandByTheWordThatIsShown() throws {
        let (screen, menu) = try field(russian), session = try XCTUnwrap(screen.painter.field?.session)
        screen.edit(0, session: session, range: nil, text: "в", selected: nil)
        XCTAssertEqual(screen.openMenu?.selected, .paste)
        var typed = menu
        typed.type("в", at: 0)
        typed.type("ы", at: 0.1)
        XCTAssertEqual(typed.selected, .selectAll)
        typed.type("p", at: 5)
        XCTAssertEqual(typed.selected, .selectAll)
    }

    func testTheMenuIsAsWideAsItsLongestWord() throws {
        for (word, expected) in [("All", 160), ("Выделить весь текст этого поля", nil), (String(repeating: "Выделить ", count: 20), 320)] as [(String, CGFloat?)] {
            let (screen, menu) = try field(["Ruw-6m-B2m.title": word]), width = width(word, on: screen)
            XCTAssertEqual(menu.frame.width, expected ?? width.rounded(.up) + 30, word)
            if expected == nil { XCTAssertTrue((131...290).contains(width) && menu.rows.allSatisfy { $0.frame.width - 20 >= width }) }
        }
    }

    func testAWordWiderThanTheWidestMenuEndsInsideIt() throws {
        func picture(_ word: String) throws -> Data {
            let (screen, menu) = try field(["Ruw-6m-B2m.title": word]), size = size, file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            XCTAssertEqual(menu.frame.width, 320)
            Self.draws = { for time in [1.0, 3] { screen.frame(size, scale: 1, time: time) } }
            defer { Self.draws = {} }
            XCTAssertTrue(loom_host_capture(file.path, Float(size.width), Float(size.height), 1, { _, _, _, _ in EditMenuWordsTests.draws() }, { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
            return Data(try XCTUnwrap(TestPNG.decode(Data(contentsOf: file))).rgba)
        }
        let cut = try picture(String(repeating: "W", count: 40))
        XCTAssertEqual(cut, try picture(String(repeating: "W", count: 400)))
        XCTAssertNotEqual(cut, try picture(String(repeating: "M", count: 40)))
    }

    func testAScreenReaderNamesTheFieldsOfATimeAndOfACodeInTheLanguageOfTheApp() throws {
        let source = "VStack { TimePicker(time: [\"hours\": 9, \"minutes\": 5, \"seconds\": 7]).frame(width: 120, height: 30); CodeField(count: 2) }"
        let words = ["VoiceOver.Common.Time": "Время", "VoiceOver.Common.Hours": "Часы", "VoiceOver.Common.Minutes": "Минуты", "VoiceOver.Common.DigitOf": "Цифра %1$d из %2$d"]
        XCTAssertEqual(try open(source, words).accessNodes().map(\.label), ["Время", "Часы", "Минуты", "Seconds", "", "Цифра 1 из 2", "Цифра 2 из 2"])
        XCTAssertEqual(try open(source, [:]).accessNodes().map(\.label), ["Time", "Hours", "Minutes", "Seconds", "", "Digit 1 of 2", "Digit 2 of 2"])
    }
}
