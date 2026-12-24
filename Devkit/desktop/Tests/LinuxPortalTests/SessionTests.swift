import Foundation
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class SessionTests: XCTestCase {
    func testTheSessionOnPrivateBuses() throws {
        guard ProcessInfo.processInfo.environment["LOOM_SESSION_SMOKE"] != nil else { throw XCTSkip("LOOM_SESSION_SMOKE is not set") }
        var answers = 0
        HostSessionBus.shared.readLoginSession { XCTAssertEqual($0 ?? [:], [:]); answers += 1 }
        HostSessionBus.shared.readScreenSaver { XCTAssertNil($0); answers += 1 }
        HostSessionBus.shared.readPowerSaveMode { XCTAssertEqual($0 ?? -1, -1); answers += 1 }
        HostSessionBus.shared.inhibitSleep { XCTAssertNil($0); answers += 1 }
        XCTAssertEqual(answers, 4)
        XCTAssertTrue(LinuxPlatform.install())
        var events: [PlatformWorkspaceEvent] = []
        var delaysBeforeSleep: [Int?] = []
        let observations = PlatformWorkspaceEvent.allCases.map { event in
            Platform.current.workspace.observe(event) {
                XCTAssertTrue(Thread.isMainThread)
                events.append(event)
                if event == .willSleep { delaysBeforeSleep.append(try? self.set("delays")) }
            }
        }
        func check(_ name: String, _ on: Bool, _ expected: [PlatformWorkspaceEvent] = []) throws {
            events = []
            try set(name, on)
            wait { events.count >= expected.count }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertEqual(events, expected, "\(name) \(on)")
        }
        func waitForDelays(_ count: Int, _ step: String) throws {
            wait { (try? self.set("delays")) == count }
            XCTAssertEqual(try set("delays"), count, step)
        }
        let locked: [PlatformWorkspaceEvent] = [.screenDidLock, .sessionDidResignActive]
        let unlocked: [PlatformWorkspaceEvent] = [.screenDidUnlock, .sessionDidBecomeActive]

        try check("ScreenSaver", true, locked)
        try check("ScreenSaver", false, unlocked)
        try check("Displays", false, [.screensDidSleep])
        try check("Displays", true, [.screensDidWake])

        try check("bus", true)
        try waitForDelays(1, "logind started")
        try check("LockedHint", true, locked)
        try check("ScreenSaver", true)
        try check("LockedHint", false)
        try check("ScreenSaver", false, unlocked)
        try check("Active", false, [.sessionDidResignActive])
        try check("Active", true, [.sessionDidBecomeActive])

        for _ in 1 ... 2 {
            try check("PrepareForSleep", true, [.willSleep])
            try waitForDelays(0, "asleep")
            try check("PrepareForSleep", false, [.didWake])
            try waitForDelays(1, "awake")
        }
        XCTAssertEqual(delaysBeforeSleep, [1, 1])

        for service in ["org.freedesktop.login1", "bus"] {
            try check(service, false)
            try check("LockedHint", true)
            try check(service, true, locked)
            try waitForDelays(1, "\(service) restarted")
            try check("LockedHint", false, unlocked)
        }

        try check("org.freedesktop.ScreenSaver", true)
        try check("org.gnome.ScreenSaver", false)
        try check("ScreenSaver", true, locked)
        try check("ScreenSaver", false, unlocked)

        observations.forEach { $0.cancel() }
        try check("LockedHint", true)
        var second: DesktopSessionEvents? = DesktopSessionEvents(bus: LinuxSessionBus(host: HostSessionBus.shared))
        try waitForDelays(2, "second listener")
        wait { second?.isSessionAvailable == false }
        XCTAssertEqual(second?.isSessionAvailable, false)
        second = nil
        try waitForDelays(1, "second listener gone")
    }

    private func wait(until isDone: () -> Bool) {
        let end = Date().addingTimeInterval(20)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    @discardableResult private func set(_ name: String, _ on: Bool = true) throws -> Int {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gdbus")
        process.arguments = ["call", "--session", "--dest", "test.Session", "--object-path", "/test", "--method", "test.Session.Set", name, "\(on)"]
        process.standardOutput = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, name)
        return try XCTUnwrap(Int(text.split(separator: " ").last?.prefix { $0.isNumber } ?? ""), text)
    }
}
