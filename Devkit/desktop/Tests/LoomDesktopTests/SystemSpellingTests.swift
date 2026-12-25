#if LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomSpelling
import XCTest

private final class Fake {
    var preferred = ["en-US", "ru", "uk"]
    var supported = ["en-CA", "en-US", "ru-MO", "ru-RU", "uk-UA"]
    var right: [String: Set<String>] = ["en-US": ["hello", "world", "well", "the", "HELLO"], "ru-RU": ["привет", "мир"], "uk-UA": ["привіт", "мир"]]
    var guesses: [String: [String]] = [:]
    var fails = false
    var keeps = true
    var checks: [([String], [String])] = []
    var learned: [String] = []
    var reads = 0

    var host: SpellingHost {
        SpellingHost(
            preferred: { self.preferred },
            supported: {
                self.reads += 1
                return self.supported
            },
            mistakes: { languages, words in
                self.checks.append((languages, words))
                return self.fails ? nil : words.map { word in !languages.contains { self.right[$0]?.contains(word) == true } }
            },
            suggestions: { language, _, limit in Array((self.guesses[language] ?? []).prefix(limit)) },
            learn: { language, word in
                self.learned.append(language + " " + word)
                if self.keeps { self.right[language]?.insert(word) }
                return self.keeps
            })
    }
}

private final class Turns {
    var work: [() -> Void] = []
    var main: [() -> Void] = []
    var timers: [(Double, () -> Void)] = []
    var time = 1_000.0

    var turns: SpellingTurns {
        SpellingTurns(perform: { self.work.append($0) }, later: { self.timers.append((self.time + $0, $1)) }, onMain: { self.main.append($0) }, now: { self.time })
    }

    func finish() {
        while !work.isEmpty || !main.isEmpty {
            if !work.isEmpty { work.removeFirst()() }
            if !main.isEmpty { main.removeFirst()() }
        }
    }

    func pass(_ seconds: Double) {
        time += seconds
        let due = timers.filter { $0.0 <= time }
        timers.removeAll { $0.0 <= time }
        due.forEach { $0.1() }
    }

    func settle() {
        for _ in 0..<6 {
            pass(SystemSpelling.pause)
            finish()
        }
    }
}

final class SystemSpellingTests: XCTestCase {
    private let size = CGSize(width: 400, height: 560)

    override func tearDown() {
        Screen.speller = nil
        super.tearDown()
    }

    private func make(_ fake: Fake, _ turns: Turns, _ environment: [String: String] = [:]) -> (SystemSpelling, LoomSpellingChecker) {
        let service = SystemSpelling(fake.host, turns: turns.turns, environment: environment)
        return (service, LoomSpellingChecker(service: service) { _, done in done([]) })
    }

    private func marked(_ checker: LoomSpellingChecker, _ text: String) -> [String] {
        let units = Array(text.utf16)
        return checker.misspellings(in: text).map { String(decoding: units[$0], as: UTF16.self) }
    }

    func testAWholeTextIsAnsweredAtOnceInTheLanguagesOfItsWords() {
        let fake = Fake(), turns = Turns(), (_, checker) = make(fake, turns)
        let text = "hello 👩‍👩‍👧 wrold привет превет привіт @wrold #wrold wrold.com НАТО HELLO WORLDD"
        XCTAssertEqual(marked(checker, text), [])
        XCTAssertTrue(turns.work.isEmpty)
        XCTAssertEqual(turns.timers.count, 1)
        let revision = checker.revision
        turns.settle()
        XCTAssertEqual(checker.revision, revision + 1)
        XCTAssertEqual(marked(checker, text), ["wrold", "превет", "WORLDD"])
        XCTAssertEqual(fake.checks.map { $0.0.joined(separator: " ") }.sorted(), ["en-US", "ru-RU uk-UA"])
        XCTAssertFalse(fake.checks.contains { $0.1.contains { $0.contains(where: { "@#.".contains($0) }) } })
        turns.settle()
        XCTAssertTrue(turns.timers.isEmpty)
    }

    func testAnswersWaitForAQuietMoment() {
        let fake = Fake(), turns = Turns(), (_, checker) = make(fake, turns)
        _ = checker.misspellings(in: "wrold")
        let revision = checker.revision
        for word in ["teh", "knwon", "helo", "recieve"] {
            turns.pass(SystemSpelling.pause)
            turns.finish()
            _ = checker.misspellings(in: word)
            XCTAssertEqual(checker.revision, revision)
        }
        turns.settle()
        XCTAssertEqual(checker.revision, revision + 1)
        XCTAssertEqual(marked(checker, "wrold teh knwon helo recieve"), ["wrold", "teh", "knwon", "helo", "recieve"])
    }

    func testALongTextIsCheckedInParts() {
        let fake = Fake(), turns = Turns(), (_, checker) = make(fake, turns)
        let words = (0 ..< 700).map { number in "wr" + String(number, radix: 26).map { String(UnicodeScalar(UInt8(97 + Int(String($0), radix: 26)!))) }.joined() }
        let text = words.joined(separator: " ")
        _ = checker.misspellings(in: text)
        for _ in 0..<2 { turns.settle() }
        XCTAssertEqual(fake.checks.map(\.1.count), [256, 256, 188])
        XCTAssertEqual(marked(checker, text), words)
        XCTAssertEqual(fake.reads, 1)
    }

    func testAMissingLanguageIsNeverMarked() {
        let fake = Fake(), turns = Turns(), (_, checker) = make(fake, turns)
        fake.preferred = ["de-DE", "en-US", "ru"]
        _ = checker.misspellings(in: "Entschuldigung wrold превет γεια")
        turns.settle()
        XCTAssertEqual(marked(checker, "Entschuldigung wrold превет γεια"), ["превет"])
        XCTAssertEqual(fake.checks.map(\.0), [["ru-RU"]])
    }

    func testALanguageThatComesOrGoesIsNoticed() {
        let fake = Fake(), turns = Turns(), (_, checker) = make(fake, turns), text = "guten wrold"
        fake.preferred = ["de-DE", "en-US"]
        fake.right["de-DE"] = ["guten"]
        _ = checker.misspellings(in: text)
        turns.settle()
        XCTAssertEqual(marked(checker, text), [])
        fake.supported.append("de-DE")
        _ = checker.misspellings(in: "hello")
        turns.settle()
        XCTAssertEqual(marked(checker, text), [])
        turns.time += SystemSpelling.languagesLast
        _ = checker.misspellings(in: "well")
        turns.settle()
        _ = checker.misspellings(in: text)
        turns.settle()
        XCTAssertEqual(marked(checker, text), ["wrold"])
        fake.supported = []
        turns.time += SystemSpelling.languagesLast
        _ = checker.misspellings(in: "the")
        turns.settle()
        _ = checker.misspellings(in: text)
        turns.settle()
        XCTAssertEqual(marked(checker, text), [])
    }

    func testAFailureMarksNothingAndIsNotRepeatedAtOnce() {
        let fake = Fake(), turns = Turns(), (service, checker) = make(fake, turns)
        fake.fails = true
        _ = checker.misspellings(in: "wrold")
        turns.settle()
        XCTAssertTrue(service.hasFailed)
        XCTAssertEqual(marked(checker, "wrold"), [])
        turns.settle()
        XCTAssertEqual(fake.checks.count, 1)
        fake.fails = false
        turns.time += SystemSpelling.failurePause
        _ = checker.misspellings(in: "wrold")
        turns.settle()
        XCTAssertEqual(marked(checker, "wrold"), ["wrold"])
        XCTAssertEqual(fake.checks.count, 2)
    }

    func testACheckerThatHangsStopsNothing() {
        let fake = Fake(), turns = Turns(), (_, checker) = make(fake, turns)
        _ = checker.misspellings(in: "wrold")
        for _ in 0..<50 {
            turns.pass(SystemSpelling.pause)
            XCTAssertEqual(marked(checker, "wrold teh"), [])
        }
        XCTAssertEqual(turns.work.count, 1)
        turns.settle()
        XCTAssertEqual(marked(checker, "wrold teh"), ["wrold", "teh"])
    }

    func testGuessesComeOnceAndNotTooLate() {
        let fake = Fake(), turns = Turns(), (service, checker) = make(fake, turns)
        fake.guesses = ["ru-RU": ["привет", "приветы"], "uk-UA": ["привіт", "привет"]]
        _ = checker.misspellings(in: "превет")
        turns.settle()
        var answers: [[String]] = []
        service.suggestions(for: "превет", .cyrillic, limit: 3, isWanted: { true }) { answers.append($0) }
        turns.finish()
        XCTAssertEqual(answers, [["привет", "привіт", "приветы"]])
        turns.pass(SystemSpelling.longestSearch)
        XCTAssertEqual(answers.count, 1)
        service.suggestions(for: "превет", .cyrillic, limit: 3, isWanted: { true }) { answers.append($0) }
        turns.pass(SystemSpelling.longestSearch)
        XCTAssertEqual(answers.last, [])
        turns.finish()
        XCTAssertEqual(answers.count, 2)
        service.suggestions(for: "превет", .cyrillic, limit: 3, isWanted: { false }) { answers.append($0) }
        turns.finish()
        XCTAssertEqual(answers.last, [])
    }

    func testLearningWritesToTheFirstLanguage() {
        let fake = Fake(), turns = Turns(), (_, checker) = make(fake, turns)
        _ = checker.misspellings(in: "loomish превет")
        turns.settle()
        checker.ignore("loomish")
        turns.finish()
        XCTAssertEqual(fake.learned, [])
        checker.learn("превет")
        turns.finish()
        XCTAssertEqual(fake.learned, ["ru-RU превет"])
        XCTAssertEqual(marked(checker, "loomish превет"), [])
    }

    func testAWordTheSystemCannotKeepGoesToTheFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("speller-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let fake = Fake(), environment = ["LANG": "en_US.UTF-8", "XDG_DATA_HOME": folder.path, "XDG_DATA_DIRS": folder.path, "LOCALAPPDATA": folder.path]
        let checker = Speller.make(environment: environment, home: folder, inBackground: false, system: fake.host)
        XCTAssertEqual(marked(checker, "hello wrold loomish gpuish"), ["wrold", "loomish", "gpuish"])
        checker.learn("loomish")
        let file = folder.appendingPathComponent("LoomDesktop/spelling.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        fake.keeps = false
        checker.learn("gpuish")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "gpuish\n")
        XCTAssertEqual(fake.learned, ["en-US loomish", "en-US gpuish"])
        XCTAssertEqual(marked(checker, "hello wrold loomish gpuish"), ["wrold"])
    }

    func testADictionaryOfTheUserWinsOverTheSystem() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("speller-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "SET UTF-8\n".write(to: folder.appendingPathComponent("en_US.aff"), atomically: true, encoding: .utf8)
        try "1\nloomish\n".write(to: folder.appendingPathComponent("en_US.dic"), atomically: true, encoding: .utf8)
        let fake = Fake(), environment = ["DICPATH": folder.path, "LANG": "en_US.UTF-8", "XDG_DATA_HOME": folder.path, "XDG_DATA_DIRS": folder.path, "LOCALAPPDATA": folder.path]
        let checker = Speller.make(environment: environment, home: folder, inBackground: false, system: fake.host)
        XCTAssertEqual(marked(checker, "hello loomish превет привет"), ["hello", "превет"])
        XCTAssertEqual(fake.checks.map(\.1), [["превет"], ["привет"]])
    }

    func testCheckingATextUsesTheSystem() throws {
        let fake = Fake(), home = URL(fileURLWithPath: "/missing"), environment = ["LANG": "en_US.UTF-8", "XDG_DATA_HOME": "/missing", "XDG_DATA_DIRS": "/missing"]
        fake.guesses = ["en-US": ["world", "word"]]
        XCTAssertEqual(try Speller.check("hello wrold превет", environment: environment, home: home, system: fake.host), ["wrold: world, word", "превет"])
        XCTAssertEqual(try Speller.check("hello", environment: environment, home: home, system: fake.host), [])
        XCTAssertThrowsError(try Speller.check("γεια", environment: environment, home: home, system: fake.host))
        fake.fails = true
        XCTAssertThrowsError(try Speller.check("hello", environment: environment, home: home, system: fake.host)) { XCTAssertTrue("\($0)".contains("does not answer")) }
    }

    func testTheTagsOfWindowsKeepTheirScript() {
        let fake = Fake()
        fake.supported = ["sr-Cyrl-RS", "sr-Latn-RS", "en-US", "pt-PT", "pt-BR"]
        func chosen(_ preferred: [String], _ script: LoomSpellingScript) -> [String] {
            fake.preferred = preferred
            return SystemSpelling.Languages(fake.host, [:]).chosen(script)
        }
        XCTAssertEqual(chosen(["sr-Latn-RS"], .latin), ["sr-Latn-RS", "en-US"])
        XCTAssertEqual(chosen(["sr-Latn-RS"], .cyrillic), ["sr-Cyrl-RS"])
        XCTAssertEqual(chosen(["pt-BR", "en-GB"], .latin), ["pt-BR", "en-US"])
        XCTAssertEqual(chosen(["pt"], .latin), ["pt-PT", "en-US"])
        XCTAssertEqual(chosen(["en-US"], .cyrillic), ["sr-Cyrl-RS"])
        fake.supported = ["sr-Cyrl-RS", "en-US"]
        XCTAssertEqual(chosen(["sr-Latn-RS"], .latin), [])
        XCTAssertEqual(SystemSpelling.Languages(fake.host, ["LANG": "pt_BR.UTF-8"]).own.first, "pt_BR")
    }

    func testNothingIsLeftWhenTheCheckerGoes() {
        let fake = Fake(), turns = Turns()
        weak var gone: SystemSpelling?
        do {
            let (service, checker) = make(fake, turns)
            gone = service
            _ = checker.misspellings(in: "wrold")
            turns.pass(SystemSpelling.pause)
        }
        XCTAssertNil(gone)
        turns.settle()
        XCTAssertTrue(turns.timers.isEmpty)
    }

    func testTheRealQueuesAnswerOnTheMainThread() {
        let fake = Fake(), service = SystemSpelling(fake.host), checker = LoomSpellingChecker(service: service) { _, done in done([]) }
        _ = checker.misspellings(in: "wrold")
        let answered = expectation(description: "answered")
        checker.onChange = {
            XCTAssertTrue(Thread.isMainThread)
            answered.fulfill()
        }
        wait(for: [answered], timeout: 20)
        XCTAssertEqual(marked(checker, "wrold"), ["wrold"])
    }

    #if os(Windows)
    func testTheSpellCheckerOfWindowsAnswers() throws {
        guard ProcessInfo.processInfo.environment["LOOM_SPELLING_SMOKE"] != nil else { throw XCTSkip("LOOM_SPELLING_SMOKE lets this test ask the English spell checker of Windows") }
        XCTAssertFalse(SpellingHost.windows.preferred().isEmpty)
        let service = SystemSpelling(.windows, environment: ["LANG": "en_US"]), checker = LoomSpellingChecker(service: service) { _, done in done([]) }
        let text = "👍🏽 I cannot beleive it, wrold-wide", answered = expectation(description: "answered")
        XCTAssertEqual(marked(checker, text), [])
        checker.onChange = { answered.fulfill() }
        wait(for: [answered], timeout: 20)
        XCTAssertEqual(marked(checker, text), ["beleive", "wrold"])
        let found = expectation(description: "found")
        var guesses: [String] = []
        checker.suggestions(for: "beleive") {
            guesses = $0
            found.fulfill()
        }
        wait(for: [found], timeout: 20)
        XCTAssertEqual(guesses, ["believe"])
    }
    #endif

    func testAFieldMarksAndCorrectsAndASecretOneAsksNothing() throws {
        prepareDesktopText()
        let fake = Fake(), turns = Turns(), (_, checker) = make(fake, turns)
        fake.guesses = ["en-US": ["world"], "ru-RU": ["привет"]]
        Screen.speller = checker
        let source = "state text = \"\"\nstate word = \"\"\nVStack { TextField(\"Message\", text: $text).id(\"name\").lineLimit(5).frame(width: 400, height: 90); TextField(\"Password\", text: $word).id(\"secret\").lineLimit(5).secure() }"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        func draw() { screen.frame(size, scale: 1, time: 0) }
        draw()
        XCTAssertTrue(screen.focus(on: "secret"))
        draw()
        screen.paste("hunter wrold ")
        for _ in 0..<4 { draw() }
        turns.settle()
        XCTAssertEqual(fake.checks.count, 0)
        XCTAssertTrue(screen.focus(on: "name"))
        draw()
        let field = try XCTUnwrap(screen.painter.field)
        screen.paste("👍🏽 wrold, превет hello ")
        draw()
        XCTAssertEqual(field.spelling.marks, [])
        turns.settle()
        draw()
        XCTAssertEqual(field.spelling.marks, [5..<10, 12..<18])
        XCTAssertFalse(fake.checks.contains { $0.1.contains("hunter") })
        let caret = try XCTUnwrap(screen.caret(field.session, 7..<7)), p = CGPoint(x: caret.minX + 1, y: caret.midY)
        screen.down(p, button: 1, clicks: 1, modifiers: 0)
        screen.up(p, button: 1, clicks: 1, modifiers: 0)
        turns.finish()
        draw()
        XCTAssertEqual(screen.openMenu?.rows.first?.command, .guess("world"))
        screen.choose(.guess("world"))
        draw()
        XCTAssertEqual(field.edit.text, "👍🏽 world, превет hello ")
        turns.settle()
        draw()
        XCTAssertEqual(field.spelling.marks, [12..<18])
    }

    func testAnAnswerThatComesWhileTheNextWordIsTypedLeavesThatWordAlone() throws {
        prepareDesktopText()
        let fake = Fake(), turns = Turns(), (_, checker) = make(fake, turns)
        Screen.speller = checker
        let screen = try Screen(document: LoomCompiler.compile("state text = \"\"\nTextField(\"Message\", text: $text).id(\"name\").lineLimit(5).frame(width: 400, height: 90)"), title: "", size: size, state: [:])
        func draw() { screen.frame(size, scale: 1, time: 0) }
        draw()
        XCTAssertTrue(screen.focus(on: "name"))
        draw()
        let field = try XCTUnwrap(screen.painter.field)
        func type(_ text: String) {
            for letter in text {
                screen.edit(0, session: field.session, range: nil, text: String(letter), selected: nil)
                draw()
            }
        }
        type("wrold teh")
        turns.settle()
        draw()
        XCTAssertEqual(field.spelling.marks, [0..<5])
        XCTAssertFalse(fake.checks.contains { $0.1.contains("teh") })
        type(" ")
        turns.settle()
        draw()
        XCTAssertEqual(field.spelling.marks, [0..<5, 6..<9])
        let revision = checker.revision
        for _ in 0..<5 {
            turns.settle()
            draw()
        }
        XCTAssertEqual(checker.revision, revision)
        XCTAssertTrue(turns.timers.isEmpty)
        XCTAssertFalse(field.spelling.isPending)
    }

    func testTypingTabAndALongTextDoNotWaitForACheckerThatHangs() throws {
        prepareDesktopText()
        let entered = DispatchSemaphore(value: 0), released = DispatchSemaphore(value: 0), returned = DispatchSemaphore(value: 0)
        let host = SpellingHost(preferred: { ["en-US"] }, supported: { ["en-US"] }, mistakes: { _, words in
            entered.signal()
            released.wait()
            returned.signal()
            return words.map { $0 != "hello" }
        }, suggestions: { _, _, _ in [] }, learn: { _, _ in false })
        let service = SystemSpelling(host), checker = LoomSpellingChecker(service: service) { _, done in done([]) }
        Screen.speller = checker
        let screen = try Screen(document: LoomCompiler.compile("state text = \"\"\nVStack { TextField(\"Message\", text: $text).id(\"name\").lineLimit(5).frame(width: 400, height: 90); TextField(\"Other\").id(\"other\") }"), title: "", size: size, state: [:])
        func draw() { screen.frame(size, scale: 1, time: 0) }
        draw()
        XCTAssertTrue(screen.focus(on: "name"))
        draw()
        let field = try XCTUnwrap(screen.painter.field)
        for letter in "wrold hello " {
            screen.edit(0, session: field.session, range: nil, text: String(letter), selected: nil)
            draw()
        }
        let started = expectation(description: "started")
        DispatchQueue.global().async {
            entered.wait()
            started.fulfill()
        }
        wait(for: [started], timeout: 20)
        for letter in "teh " {
            screen.edit(0, session: field.session, range: nil, text: String(letter), selected: nil)
            draw()
        }
        screen.paste(String(repeating: "hello wrold ", count: 2_000))
        for _ in 0..<60 { draw() }
        screen.key("tab", modifiers: 0)
        draw()
        XCTAssertNotEqual(screen.painter.field?.session, field.session)
        XCTAssertEqual(returned.wait(timeout: .now()), .timedOut)
        XCTAssertEqual(checker.misspellings(in: "wrold"), [])
        let answered = expectation(description: "answered")
        checker.onChange = { answered.fulfill() }
        for _ in 0..<8 { released.signal() }
        wait(for: [answered], timeout: 20)
        XCTAssertEqual(checker.misspellings(in: "wrold hello teh"), [0..<5, 12..<15])
        checker.onChange = nil
    }
}
#endif
