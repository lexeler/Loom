@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class BusySpeechTests: XCTestCase {
    private let size = CGSize(width: 300, height: 300)

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { _, _ in true }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func wait(_ screen: Screen, _ waiting: Bool) {
        screen.change(0) { $0.set("waiting", .bool(waiting)) }
        screen.frame(size, scale: 1, time: 0)
    }

    private func words(_ screen: Screen, at time: Double) -> [String] { screen.busyNodes(at: time).nodes.map(\.label) }

    func testALongWaitSaysLoadingOnceAndDoneOnce() throws {
        let screen = try open("state waiting = false\nVStack { Button(\"Send\").onTap {}.busy(waiting) }")
        XCTAssertEqual(words(screen, at: 1), [])
        XCTAssertNil(screen.busyNodes(at: 1).next)
        wait(screen, true)
        XCTAssertEqual(words(screen, at: 2), [])
        XCTAssertEqual(try XCTUnwrap(screen.busyNodes(at: 2.1).next), 2.25, accuracy: 1e-9)
        let spoken = screen.busyNodes(at: 2.25)
        XCTAssertEqual(spoken.nodes.map(\.label), ["Loading"])
        XCTAssertTrue(spoken.nodes.allSatisfy { $0.speaks && $0.role == .text && $0.allowed.isEmpty })
        XCTAssertNil(spoken.next)
        XCTAssertEqual(words(screen, at: 9), ["Loading"])
        wait(screen, false)
        XCTAssertEqual(words(screen, at: 10), ["Done"])
        XCTAssertEqual(screen.busyNodes(at: 10.5).next, 12)
        XCTAssertEqual(words(screen, at: 11.9), ["Done"])
        XCTAssertEqual(words(screen, at: 12), [])
        XCTAssertNil(screen.busyNodes(at: 12).next)
    }

    func testAShortWaitIsSilentAndTheNextOneIsTimedAnew() throws {
        let screen = try open("state waiting = false\nVStack { Text(\"Send\").busy(waiting) }")
        wait(screen, true)
        XCTAssertEqual(words(screen, at: 1), [])
        wait(screen, false)
        XCTAssertEqual(words(screen, at: 1.2), [])
        XCTAssertNil(screen.busyNodes(at: 1.2).next)
        wait(screen, true)
        XCTAssertEqual(words(screen, at: 1.3), [])
        XCTAssertEqual(words(screen, at: 1.5), [])
        XCTAssertEqual(words(screen, at: 1.55), ["Loading"])
    }

    func testAHiddenBusyViewAndACoveredScreenAreSilent() throws {
        let hidden = try open("state waiting = true\nVStack { Text(\"Send\").busy(waiting).hidden(true) }")
        XCTAssertEqual(words(hidden, at: 0), [])
        XCTAssertEqual(words(hidden, at: 1), [])

        let window = try open("state modal = false\nVStack { Media(\"screen:child\").frame(width: 200, height: 100).accessibility(role: modal ? \"none\" : \"\") }")
        let child = try open("state waiting = true\nVStack { Text(\"Send\").busy(waiting) }")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        XCTAssertEqual(words(window, at: 1), [])
        XCTAssertEqual(words(window, at: 2), ["Loading"])
        window.change(0) { $0.set("modal", .bool(true)) }
        window.frame(size, scale: 1, time: 0)
        wait(child, false)
        XCTAssertEqual(words(window, at: 3), [])
    }

    func testAWaitThatEndedUnheardIsForgotten() throws {
        let window = try open("state away = false\nVStack { if !away { Media(\"screen:child\").frame(width: 200, height: 100) } }")
        let child = try open("state waiting = true\nVStack { Text(\"Send\").busy(waiting) }")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        func words(_ time: Double, _ frame: UInt32) -> [String] { window.busyNodes(at: time, frame: frame).nodes.map(\.label) }
        func leave(_ away: Bool) {
            window.change(0) { $0.set("away", .bool(away)) }
            window.frame(size, scale: 1, time: 0)
        }
        XCTAssertEqual(words(1, .max), [])
        XCTAssertEqual(words(2, 0), ["Loading"])
        leave(true)
        XCTAssertEqual(words(3, 1), [])
        wait(child, false)
        leave(false)
        XCTAssertEqual(words(90, 2), [])

        wait(child, true)
        XCTAssertEqual(words(91, 3), [])
        XCTAssertEqual(words(92, 4), ["Loading"])
        XCTAssertEqual(words(92, 4), ["Loading"])
        wait(child, false)
        XCTAssertEqual(words(180, 6), [])

        wait(child, true)
        XCTAssertEqual(words(181, 7), [])
        XCTAssertEqual(words(182, 8), ["Loading"])
        XCTAssertEqual(words(270, 10), [])
        XCTAssertEqual(words(271, 11), ["Loading"])
    }

    func testAScreenHiddenFromReadersIsSilent() throws {
        let window = try open("VStack { Media(\"screen:child\").frame(width: 200, height: 100) }")
        let child = try open("state waiting = true\nVStack { Text(\"Send\").busy(waiting) }")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        child.isAccessibilityHidden = true
        for time in [1.0, 2, 3] {
            XCTAssertEqual(words(window, at: time), [])
            XCTAssertNil(window.busyNodes(at: time).next)
        }
        child.isAccessibilityHidden = false
        XCTAssertEqual(words(window, at: 4), [])
        XCTAssertEqual(words(window, at: 5), ["Loading"])
    }

    func testAnAnswerIsAskedWithoutDone() throws {
        let screen = try open("state waiting = true\nVStack { Text(\"Send\").busy(waiting) }")
        XCTAssertEqual(words(screen, at: 0), [])
        XCTAssertEqual(words(screen, at: 1), ["Loading"])
        XCTAssertTrue(screen.confirm([.string("Failed"), .string("Try again?"), .string("OK")]) { _ in })
        wait(screen, false)
        XCTAssertEqual(words(screen, at: 2), [])
    }

    func testItSpeaksTheWordsOfTheHost() throws {
        let screen = try open("state waiting = true\nVStack { Text(\"Send\").busy(waiting) }")
        screen.environment.strings = ["VoiceOver.Common.Loading": "Lädt", "VoiceOver.Common.Done": "Fertig"]
        XCTAssertEqual(words(screen, at: 0), [])
        XCTAssertEqual(words(screen, at: 1), ["Lädt"])
        wait(screen, false)
        XCTAssertEqual(words(screen, at: 2), ["Fertig"])
    }

    func testNothingIsTimedWithoutAScreenReader() throws {
        let screen = try open("state waiting = true\nVStack { Text(\"Send\").busy(waiting) }")
        for time in stride(from: 0.0, to: 2, by: 0.1) { screen.frame(size, scale: 1, time: time) }
        XCTAssertFalse(loom_access_active())
        XCTAssertNil(screen.busySpeech.next)
        XCTAssertNil(screen.busySpeech.word)
    }
}
