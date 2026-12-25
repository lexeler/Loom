import LoomCore
import XCTest

final class EditCommandTests: XCTestCase {
    private let commands = LoomEditCommand.editing + [.copyLink]

    func testEveryCommandHasItsOwnTextOfTheApp() {
        let texts = ["VoiceOver.Common.Undo": "Отменить", "VoiceOver.Common.Redo": "Повторить", "uRl-iY-unG.title": "Вырезать", "x3v-GG-iWU.title": "Копировать", "gVA-U4-sdL.title": "Вставить",
                     "pa3-QI-u2k.title": "Удалить", "Ruw-6m-B2m.title": "Выбрать все", "Text.Context.Copy.Link": "Копировать ссылку"]
        XCTAssertEqual(commands.map { $0.title { texts[$0] } }, ["Отменить", "Повторить", "Вырезать", "Копировать", "Вставить", "Удалить", "Выбрать все", "Копировать ссылку"])
    }

    func testACommandWithoutATextOfTheAppStaysEnglish() {
        let english = ["Undo", "Redo", "Cut", "Copy", "Paste", "Delete", "Select All", "Copy Link"]
        XCTAssertEqual(commands.map { $0.title { _ in nil } }, english)
        XCTAssertEqual(commands.map { $0.title { $0 } }, english)
        XCTAssertEqual(LoomAppText("Key", "Word").text { _ in "" }, "")
    }

    func testTheLinesOfTheSpellingAreNotLookedUp() {
        var asked: [String] = []
        let titles = [LoomEditCommand.guess("world"), .noGuesses, .ignoreSpelling, .learnSpelling].map { command in
            command.title {
                asked.append($0)
                return "other"
            }
        }
        XCTAssertEqual(titles, ["world", "No Guesses Found", "Ignore Spelling", "Learn Spelling"])
        XCTAssertEqual(asked, [])
    }
}
