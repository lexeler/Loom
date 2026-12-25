#if LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import LoomUI
import XCTest

final class UserScreensTests: XCTestCase {
    private var root = URL(fileURLWithPath: NSTemporaryDirectory())
    private var notes: [String] = []
    private let prelude = "let pageInset = 20\ncomponent Title(text) { Text(text).font(size: 14) }"

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("user-screens-" + UUID().uuidString)
        try write("screens/prelude.loom", prelude)
        try write("screens/page.loom", "state count = 1\nVStack { Title(text: \"Page\").id(\"title\")\nText(\"\\(pageInset)\").id(\"inset\") }")
        try write("screens/pay.loom", "meta sensitive = true\nText(\"\\(pageInset)\").id(\"inset\")")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("mine"), withIntermediateDirectories: true)
        Log.record = { self.notes.append($0) }
    }

    override func tearDownWithError() throws {
        Log.record = nil
        try FileManager.default.removeItem(at: root)
    }

    private func write(_ path: String, _ source: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try source.write(to: file, atomically: true, encoding: .utf8)
    }

    private func options(_ name: String = "page") throws -> Options {
        try Options([root.appendingPathComponent("screens/\(name).loom").path, "--overrides", root.appendingPathComponent("mine").path])
    }

    private func text(_ id: String, in options: Options) throws -> String? {
        let screen = try Screen(options)
        screen.frame(CGSize(width: 300, height: 300), scale: 1, time: 0)
        var found: String?
        screen.runtime.root.forEachDescendant { if $0.style.id == id { found = $0.style.text } }
        return found ?? (screen.runtime.root.style.id == id ? screen.runtime.root.style.text : nil)
    }

    func testAnEmptyFolderChangesNothing() throws {
        XCTAssertEqual(try text("inset", in: options()), "20")
        XCTAssertEqual(notes, [])
    }

    func testTheComponentsOfTheUserReachEveryScreen() throws {
        try write("mine/components.loom", "let pageInset = 31\ncomponent Title(text) { Text(text + \"!\") }")
        XCTAssertEqual(try text("inset", in: options()), "31")
        XCTAssertEqual(try text("title", in: options()), "Page!")
        XCTAssertEqual(notes, [])
    }

    func testAChangedScreenReplacesItsOwn() throws {
        try write("mine/page.loom", "state count = 1\nText(\"mine \\(pageInset)\").id(\"inset\")")
        XCTAssertEqual(try text("inset", in: options()), "mine 20")
        try write("mine/page.loom", "Text(\"mine\").id(\"inset\")")
        XCTAssertEqual(try text("inset", in: options()), "20")
        XCTAssertEqual(notes.count, 1)
        XCTAssertTrue(notes.first?.contains("missing state: count") == true, notes.description)
    }

    func testBrokenComponentsLeaveTheScreenAndSayWhy() throws {
        try write("mine/components.loom", "component Title(text) { Text(nothing) }")
        XCTAssertEqual(try text("inset", in: options()), "20")
        XCTAssertEqual(notes.count, 1)
        XCTAssertTrue(notes.first?.contains("components.loom is not used") == true, notes.description)
    }

    func testAChangedScreenCallsTheAppButNothingSensitive() throws {
        try write("app/prelude.loom", prelude)
        try write("app/TelegramLibraries.json", """
        [{"name":"card","summary":"","functions":[{"name":"open","summary":"","kind":"action","access":"app"},
        {"name":"send","summary":"","kind":"action","access":"app","sensitive":"money"}]},
        {"name":"auth","summary":"","sensitive":"signIn","functions":[{"name":"leave","summary":"","kind":"action","access":"app"}]}]
        """)
        func options() throws -> Options {
            try Options([root.appendingPathComponent("screens/card.loom").path, "--prelude", root.appendingPathComponent("app/prelude.loom").path,
                         "--overrides", root.appendingPathComponent("mine").path])
        }
        try write("screens/card.loom", "import card\nText(\"own\").id(\"inset\").onTap { card.open() }")
        try write("mine/card.loom", "import card\nText(\"mine\").id(\"inset\").onTap { card.open() }")
        XCTAssertEqual(try text("inset", in: options()), "mine")
        XCTAssertEqual(notes, [])
        try write("mine/card.loom", "import card\nText(\"mine\").id(\"inset\").onTap { card.send() }")
        XCTAssertEqual(try text("inset", in: options()), "own")
        XCTAssertTrue(notes.last?.contains("card.send moves money") == true, notes.description)
        try write("mine/card.loom", "import auth\nText(\"mine\").id(\"inset\").onTap { auth.leave() }")
        XCTAssertEqual(try text("inset", in: options()), "own")
        XCTAssertTrue(notes.last?.contains("auth.leave signs in or out") == true, notes.description)
    }

    func testASensitiveScreenStaysAsItIs() throws {
        try write("mine/components.loom", "let pageInset = 31")
        XCTAssertEqual(try text("inset", in: options("pay")), "20")
    }

    func testComponentsThatCannotBeReadSayWhy() throws {
        let file = root.appendingPathComponent("mine/components.loom")
        func refused(_ reason: String, line: UInt = #line) throws {
            notes = []
            XCTAssertEqual(try text("inset", in: options()), "20", line: line)
            XCTAssertEqual(notes.count, 1, notes.description, line: line)
            XCTAssertTrue(notes.first?.hasPrefix("components.loom is not used: ") == true && notes.first?.contains(reason) == true, notes.description, line: line)
            try FileManager.default.removeItem(at: file)
        }
        try Data([0x6c, 0x65, 0x74, 0xff, 0xfe]).write(to: file)
        try refused("UTF-8")
        try Data(repeating: UInt8(ascii: "\n"), count: 1 << 20 + 1).write(to: file)
        try refused("at most 1 MiB")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        try refused("regular Loom source file")
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: root.appendingPathComponent("gone.loom"))
        try refused("regular Loom source file")
    }

    func testAChangedSensitiveScreenSaysWhyItIsNotUsed() throws {
        try write("mine/pay.loom", "Text(\"mine\").id(\"inset\")")
        XCTAssertEqual(try text("inset", in: options("pay")), "20")
        XCTAssertEqual(notes, ["pay is a sensitive screen and can't be changed"])
    }

    func testPicturesComeFromBothFolders() throws {
        func picture(_ width: Int) -> String { "<svg viewBox=\"0 0 \(width) 10\"><path d=\"M0 0h\(width)v10H0z\"/></svg>" }
        func screen() throws -> Document {
            let options = try options("card")
            return try XCTUnwrap(try Screen(options).runtime.document)
        }
        func same(_ width: Int) throws -> Document { try LoomCompiler.compile("Svg(\"\"\"\(picture(width))\"\"\").id(\"art\")") }
        try write("screens/card.loom", "Svg(\"logo.svg\").id(\"art\")")
        try write("screens/logo.svg", picture(10))
        try write("mine/components.loom", "let pageInset = 31")
        XCTAssertEqual(try screen().vectors, try same(10).vectors)
        try write("mine/card.loom", "Svg(\"logo.svg\").id(\"art\")")
        XCTAssertEqual(try screen().vectors, try same(10).vectors)
        try write("mine/logo.svg", picture(20))
        XCTAssertEqual(try screen().vectors, try same(20).vectors)
        XCTAssertNotEqual(try same(10).vectors, try same(20).vectors)
        XCTAssertEqual(notes, [])
    }

    func testAChangedScreenImportsTheModulesOfItsOwn() throws {
        try write("screens/parts.loom", "component Part() { Text(\"part\").id(\"inset\") }")
        try write("screens/page.loom", "import \"./parts.loom\"\nPart()")
        try write("mine/page.loom", "import \"./parts.loom\"\nVStack { Part() }")
        XCTAssertEqual(try text("inset", in: options()), "part")
        try write("mine/parts.loom", "component Part() { Text(\"my part\").id(\"inset\") }")
        XCTAssertEqual(try text("inset", in: options()), "my part")
        XCTAssertEqual(notes, [])
    }

    func testALinkedFolderKeepsItsModules() throws {
        try write("screens/parts.loom", "component Part() { Text(\"\\(pageInset)\").id(\"inset\") }")
        try write("screens/page.loom", "import \"./parts.loom\"\nText(\"\\(pageInset)\").id(\"inset\")")
        try write("mine/components.loom", "let pageInset = 31")
        let link = root.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("screens"))
        let options = try Options([link.appendingPathComponent("page.loom").path, "--overrides", root.appendingPathComponent("mine").path])
        XCTAssertEqual(try text("inset", in: options), "31")
        XCTAssertEqual(notes, [])
    }

    func testAScreenDeeperThanTheLimitIsNotUsed() throws {
        func nested(_ depth: Int) -> String {
            "state count = 1\n" + String(repeating: "VStack { ", count: depth) + "Text(\"mine\").id(\"inset\")" + String(repeating: " }", count: depth)
        }
        try write("mine/page.loom", nested(20))
        XCTAssertEqual(try text("inset", in: options()), "mine")
        XCTAssertEqual(notes, [])
        try write("mine/page.loom", nested(66))
        XCTAssertNoThrow(try LoomCompiler.compile(nested(66)))
        XCTAssertEqual(try text("inset", in: options()), "20")
        XCTAssertEqual(notes.count, 1, notes.description)
    }

    func testOpeningAScreenRunsNothingElseOnTheMainThread() throws {
        try write("mine/components.loom", "let pageInset = 31")
        var events = 0
        DispatchQueue.main.async { events += 1 }
        let screen = try Screen(options())
        XCTAssertEqual(events, 0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(events, 1)
        withExtendedLifetime(screen) {}
    }

    func testFiftyReloadsKeepNothing() throws {
        final class Kept { weak var components: LoomUserPrelude? }
        let file = root.appendingPathComponent("screens/page.loom")
        let prelude = try Prelude.cached(options().prelude)
        let bundled = try Screen.compile(file, prelude: prelude)
        let kept = (0..<50).map { _ in Kept() }
        func reload(_ entry: Kept) {
            let components = LoomUserPrelude()
            entry.components = components
            let served = UserScreens.serve("page", bundled: bundled, from: file, prelude: prelude, in: root.appendingPathComponent("mine"), with: components)
            XCTAssertNotEqual(served.document, bundled)
        }
        for (index, entry) in kept.enumerated() {
            try write("mine/components.loom", "let pageInset = \(100 + index)")
            reload(entry)
        }
        let deadline = Date().addingTimeInterval(10)
        while kept.contains(where: { $0.components != nil }), Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(kept.filter { $0.components != nil }.count, 0)
    }

    func testOpeningAScreenLeavesTheCompilerInPlace() throws {
        try write("mine/components.loom", "let pageInset = 31")
        _ = try Screen(options())
        let compile = LoomCompilation.compile
        defer { LoomCompilation.compile = compile }
        var compiles = 0
        LoomCompilation.compile = {
            compiles += 1
            return try compile($0, $1, $2, $3)
        }
        XCTAssertEqual(try text("inset", in: options()), "31")
        XCTAssertEqual(compiles, 1)
    }

    func testAChangedScreenDoesNotWaitForTheComponentsOfItsOwn() throws {
        try write("mine/components.loom", "let pageInset = 31")
        try write("mine/page.loom", "state count = 1\nText(\"mine \\(pageInset)\").id(\"inset\")")
        _ = try Screen(options())
        let compile = LoomCompilation.compile
        defer { LoomCompilation.compile = compile }
        var sources: [String] = []
        LoomCompilation.compile = {
            sources.append($0)
            return try compile($0, $1, $2, $3)
        }
        XCTAssertEqual(try text("inset", in: options()), "mine 31")
        XCTAssertEqual(sources.count, 1)
        XCTAssertTrue(sources.first?.contains("mine") == true)
    }

    func testComponentsThatTakeTooLongLeaveTheScreen() throws {
        try write("mine/components.loom", "let pageInset = 31")
        _ = try Screen(options())
        let compile = LoomCompilation.compile, started = DispatchSemaphore(value: 0), gate = DispatchSemaphore(value: 0)
        LoomCompilation.compile = {
            started.signal()
            gate.wait()
            return try compile($0, $1, $2, $3)
        }
        defer { LoomCompilation.compile = compile }
        let file = root.appendingPathComponent("screens/page.loom")
        let prelude = try Prelude.cached(options().prelude), bundled = try Screen.compile(file, prelude: prelude)
        let components = LoomUserPrelude(), begun = Date()
        let served = UserScreens.serve("page", bundled: bundled, from: file, prelude: prelude, in: root.appendingPathComponent("mine"), with: components, patience: 0.3)
        XCTAssertLessThan(Date().timeIntervalSince(begun), 5)
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        gate.signal()
        XCTAssertEqual(served.document, bundled)
        XCTAssertEqual(notes.count, 1)
        XCTAssertTrue(notes.first?.contains("took too long to compile") == true, notes.description)
        XCTAssertTrue(components.waitUntilIdle())
    }

    func testAnOpenedDocumentFollowsTheSameFolder() throws {
        XCTAssertEqual(try options().sibling("pay")?.overrides, try options().overrides)
        XCTAssertThrowsError(try Options([root.appendingPathComponent("screens/page.loom").path, "--overrides", root.appendingPathComponent("none").path]))
    }
}
#endif
