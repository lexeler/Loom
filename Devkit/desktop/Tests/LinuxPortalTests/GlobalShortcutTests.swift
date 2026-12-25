import Foundation
import HostInput
import PlatformLinux
import PlatformServices
import PlatformWindows
import XCTest
@testable import LinuxPortal

final class GlobalShortcutTests: XCTestCase {
    private var programs: [Process] = []

    override func tearDown() {
        for program in programs where program.isRunning {
            program.terminate()
            program.waitUntilExit()
        }
        programs = []
    }

    func testOnlyAnX11SessionHasGlobalShortcuts() {
        XCTAssertNotNil(LinuxPlatform.globalShortcuts(environment: ["DISPLAY": ":0"]))
        XCTAssertNotNil(LinuxPlatform.globalShortcuts(environment: ["DISPLAY": ":0", "XDG_SESSION_TYPE": "x11", "WAYLAND_DISPLAY": ""]))
        for environment in [[:], ["DISPLAY": ""], ["DISPLAY": ":0", "WAYLAND_DISPLAY": "wayland-0"], ["DISPLAY": ":0", "XDG_SESSION_TYPE": "wayland"]] {
            XCTAssertNil(LinuxPlatform.globalShortcuts(environment: environment), "\(environment)")
        }
        let base = Platform.current.input
        let without = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle())
        XCTAssertEqual(without.input.hasMonitoringPermission, base.hasMonitoringPermission)
        let with = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(), shortcuts: LinuxPlatform.globalShortcuts(environment: ["DISPLAY": ":0"]))
        XCTAssertTrue(with.input.hasMonitoringPermission)
    }

    func testListenersHearKeysAndButtonsBehindAnotherWindow() throws {
        let input = try installedInput()
        var first: [PlatformShortcutEvent] = [], second: [PlatformShortcutEvent] = []
        try press()
        XCTAssertEqual(listening(), 0)
        let one = try XCTUnwrap(input.monitorGlobalShortcuts { first.append($0) })
        let two = try XCTUnwrap(input.monitorGlobalShortcuts { second.append($0) })
        waitUntil { listening() == 1 }
        XCTAssertEqual(listening(), 1)
        XCTAssertNil(WindowsGlobalShortcuts(host: HostShortcuts()).monitorShortcuts { _ in })
        try press()
        let shift = PlatformModifierFlags.shift.rawValue, option = PlatformModifierFlags.option.rawValue
        let pressed: [PlatformShortcutEvent] = [
            .keyDown(79, isRepeat: false), .keyUp(79), .keyDown(126, isRepeat: false), .keyUp(126), .keyDown(16, isRepeat: false), .keyUp(16),
            .modifierChanged(keyCode: 60, flags: shift, isPressed: true), .modifierChanged(keyCode: 61, flags: shift | option, isPressed: true),
            .modifierChanged(keyCode: 60, flags: option, isPressed: false), .modifierChanged(keyCode: 61, flags: 0, isPressed: false),
            .mouseDown(2), .mouseUp(2), .mouseDown(3), .mouseUp(3), .mouseDown(4), .mouseUp(4),
        ]
        XCTAssertEqual(first, pressed)
        one.cancel()
        try run("setxkbmap", "de")
        defer { try? run("setxkbmap", "us") }
        try press()
        XCTAssertEqual(first, pressed)
        XCTAssertEqual(second, pressed + pressed)
        two.cancel()
        waitUntil { listening() == 0 }
        XCTAssertEqual(listening(), 0)
        try press()
        XCTAssertEqual(second, pressed + pressed)
    }

    func testAHeldKeyStaysDownAndIsForgottenWhenListeningStops() throws {
        let input = try installedInput()
        defer { try? run("xdotool", "keyup", "196") }
        var heard: [PlatformShortcutEvent] = []
        let first = try XCTUnwrap(input.monitorGlobalShortcuts { heard.append($0) })
        try run("xdotool", "keydown", "196", "mousedown", "8")
        wait(1.5)
        XCTAssertEqual(heard, [.keyDown(79, isRepeat: false), .mouseDown(3)])
        try run("xdotool", "mouseup", "8")
        wait(0.3)
        XCTAssertEqual(heard, [.keyDown(79, isRepeat: false), .mouseDown(3), .mouseUp(3)])
        first.cancel()
        heard = []
        let second = try XCTUnwrap(input.monitorGlobalShortcuts { heard.append($0) })
        try run("xdotool", "keyup", "196")
        wait(0.3)
        XCTAssertEqual(heard, [])
        try run("xdotool", "key", "196")
        wait(0.3)
        XCTAssertEqual(heard, [.keyDown(79, isRepeat: false), .keyUp(79)])
        second.cancel()
    }

    func testWaitingForKeysTakesNoProcessorTime() throws {
        let input = try installedInput()
        let observation = try XCTUnwrap(input.monitorGlobalShortcuts { _ in })
        waitUntil { listening() == 1 }
        let thread = try XCTUnwrap(threads().first)
        func ticks() throws -> [String] {
            let fields = try String(contentsOfFile: "/proc/self/task/\(thread)/stat", encoding: .utf8).split(separator: ")").last?.split(separator: " ") ?? []
            return fields[11...12].map(String.init)
        }
        func switches() throws -> [String] {
            try String(contentsOfFile: "/proc/self/task/\(thread)/status", encoding: .utf8).split(separator: "\n").filter { $0.contains("ctxt_switches") }.map(String.init)
        }
        wait(0.5)
        let before = (try ticks(), try switches())
        wait(5)
        XCTAssertEqual(try ticks(), before.0)
        XCTAssertEqual(try switches(), before.1)
        observation.cancel()
    }

    private func installedInput() throws -> PlatformInput {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_KEYBOARD_SMOKE"] == "1")
        let saved = Platform.current
        addTeardownBlock { Platform.install(saved) }
        LinuxPlatform.install()
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        other.arguments = ["xclock"]
        other.standardOutput = FileHandle.nullDevice
        try other.run()
        programs.append(other)
        try run("xdotool", "search", "--sync", "--onlyvisible", "--name", "xclock", "windowfocus", "--sync")
        return Platform.current.input
    }

    private func press() throws {
        try run("xdotool", "key", "196", "key", "111", "key", "29", "keydown", "62", "keydown", "108", "keyup", "62", "keyup", "108", "click", "1", "click", "2", "click", "8", "click", "9")
        wait(0.5)
    }

    private func run(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        try process.run()
        waitUntil { !process.isRunning }
        guard !process.isRunning else {
            process.terminate()
            return XCTFail("\(arguments) does not end")
        }
        XCTAssertEqual(process.terminationStatus, 0, arguments.joined(separator: " "))
    }

    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    private func waitUntil(_ isDone: () -> Bool) {
        let end = Date(timeIntervalSinceNow: 10)
        while !isDone(), Date() < end { wait(0.01) }
    }

    private func listening() -> Int { threads().count }

    private func threads() -> [String] {
        let tasks = (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task")) ?? []
        return tasks.filter { (try? String(contentsOfFile: "/proc/self/task/\($0)/comm", encoding: .utf8)) == "loom-raw-input\n" }
    }

    private func idle() -> LinuxIdleTime { LinuxIdleTime(isWaylandSession: false, mutter: { nil }, screenSaver: { nil }) }
}
