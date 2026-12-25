import Foundation
import XCTest
@testable import LoomDesktop
@testable import LoomRenderer

final class SystemThemeTests: XCTestCase {
    private let day = Ink(rgb: 0xefeff3), night = Ink(rgb: 0x1c1c1e)
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        SystemTheme.isDark = false
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ text: String, _ name: String) throws -> String {
        let file = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        return file.path
    }

    private func open(_ arguments: String...) throws -> Screen {
        let screen = try Screen(Options([write("Rect().fill(.background)", "page.loom")] + arguments))
        screen.frame(CGSize(width: 100, height: 100), scale: 1, time: 0)
        return screen
    }

    private func turn(_ screen: Screen, dark: Bool) -> Ink {
        SystemTheme.isDark = dark
        screen.followSystemTheme()
        return screen.background
    }

    func testAnOpenScreenFollowsTheSystem() throws {
        let screen = try open()
        XCTAssertEqual(screen.background, day)
        XCTAssertEqual(turn(screen, dark: true), night)
        XCTAssertEqual(turn(screen, dark: false), day)
    }

    func testAScreenOpenedInTheDarkStartsDark() throws {
        SystemTheme.isDark = true
        XCTAssertEqual(try open().background, night)
    }

    func testAChosenThemeStays() throws {
        XCTAssertEqual(turn(try open("--theme", "Day"), dark: true), day)
        XCTAssertEqual(turn(try open("--mock", write(#"{"theme":"light"}"#, "light.json")), dark: true), day)
        XCTAssertEqual(turn(try open("--mock", write(#"{"theme":"dark"}"#, "dark.json")), dark: false), night)
        _ = try write(#"{"page":{"theme":"Day"}}"#, "desktop.json")
        XCTAssertEqual(turn(try open(), dark: true), day)
    }

    func testAThemeFileFollowsOnlyWithItsOwnNight() throws {
        let one = try write(##"{"Day":{"colors":{"background":"#112233"},"fonts":{},"isDark":false}}"##, "one.json")
        XCTAssertEqual(turn(try open("--theme", one), dark: true), Ink(rgb: 0x112233))
        let both = try write(##"{"Day":{"colors":{"background":"#112233"},"fonts":{},"isDark":false},"Night":{"colors":{"background":"#445566"},"fonts":{},"isDark":true}}"##, "both.json")
        SystemTheme.isDark = false
        let screen = try open("--theme", both)
        XCTAssertEqual(screen.background, Ink(rgb: 0x112233))
        XCTAssertEqual(turn(screen, dark: true), Ink(rgb: 0x445566))
    }

    func testOnlyAWindowFollowsTheSystem() throws {
        XCTAssertTrue(try Options(["page.loom"]).followsSystem)
        XCTAssertFalse(try Options(["page.loom", "--shot", "page.png"]).followsSystem)
        XCTAssertFalse(try Options(["--bench", "list", "--json", "out.json"]).followsSystem)
    }
}
