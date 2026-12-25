#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import HostInput
import PlatformServices
import PlatformWindows
import WinSDK
import XCTest
@testable import WindowsClipboard

final class ShortcutTests: XCTestCase {
    func testOneMonitorListensAtATime() throws {
        let saved = Platform.current
        defer { Platform.install(saved) }
        WindowsPlatform.install()
        let input = Platform.current.input, other = WindowsGlobalShortcuts(host: HostShortcuts())
        XCTAssertTrue(input.hasMonitoringPermission)
        let observation = try XCTUnwrap(input.monitorGlobalShortcuts { _ in })
        XCTAssertNil(other.monitorShortcuts { _ in })
        observation.cancel()
        try XCTUnwrap(other.monitorShortcuts { _ in }).cancel()
        try XCTUnwrap(input.monitorGlobalShortcuts { _ in }).cancel()
    }

    func testListenersShareOneThreadThatEndsWithThem() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_KEYBOARD_SMOKE"] == "1")
        let host = WatchedShortcuts()
        let shortcuts = WindowsGlobalShortcuts(host: host)
        var first: [PlatformShortcutEvent] = [], second: [PlatformShortcutEvent] = []
        let one = try XCTUnwrap(shortcuts.monitorShortcuts { first.append($0) })
        let two = try XCTUnwrap(shortcuts.monitorShortcuts { second.append($0) })
        press()
        let pressed: [PlatformShortcutEvent] = [
            .keyDown(79, isRepeat: false), .keyUp(79), .keyDown(126, isRepeat: false), .keyUp(126),
            .modifierChanged(keyCode: 60, flags: PlatformModifierFlags.shift.rawValue, isPressed: true), .modifierChanged(keyCode: 60, flags: 0, isPressed: false),
            .mouseDown(2), .mouseUp(2), .mouseDown(3), .mouseUp(3), .mouseDown(4), .mouseUp(4),
        ]
        XCTAssertEqual(first, pressed)
        one.cancel()
        press()
        XCTAssertEqual(first, pressed)
        XCTAssertEqual(second, pressed + pressed)
        XCTAssertEqual(host.installed, 1)
        XCTAssertEqual(WaitForSingleObject(host.thread, 0), DWORD(WAIT_TIMEOUT))
        two.cancel()
        XCTAssertEqual(WaitForSingleObject(host.thread, 5000), 0)
        press()
        XCTAssertEqual(second, pressed + pressed)
    }

    func testTheNumberPadLeavesAHeldShiftAlone() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOOM_KEYBOARD_SMOKE"] == "1")
        let hadNumLock = GetKeyState(VK_NUMLOCK) & 1 != 0
        func switchNumLock() {
            guard !hadNumLock else { return }
            keybd_event(BYTE(VK_NUMLOCK), 0x45, DWORD(KEYEVENTF_EXTENDEDKEY), 0)
            keybd_event(BYTE(VK_NUMLOCK), 0x45, DWORD(KEYEVENTF_EXTENDEDKEY | KEYEVENTF_KEYUP), 0)
        }
        func turn(_ scanCode: BYTE, up: Bool = false) { keybd_event(0, scanCode, DWORD(KEYEVENTF_SCANCODE | (up ? KEYEVENTF_KEYUP : 0)), 0) }
        switchNumLock()
        defer { switchNumLock() }
        let shortcuts = WindowsGlobalShortcuts(host: HostShortcuts())
        var heard: [PlatformShortcutEvent] = []
        let observation = try XCTUnwrap(shortcuts.monitorShortcuts { heard.append($0) })
        let f18: BYTE = 0x69, seven: BYTE = 0x47
        for (shift, keyCode) in [(0x2A, 56), (0x36, 60)] as [(BYTE, UInt16)] {
            heard = []
            turn(shift)
            turn(f18)
            turn(seven)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
            turn(f18, up: true)
            turn(seven)
            turn(f18)
            turn(f18, up: true)
            turn(seven, up: true)
            turn(shift, up: true)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
            XCTAssertEqual(heard, [
                .modifierChanged(keyCode: keyCode, flags: PlatformModifierFlags.shift.rawValue, isPressed: true), .keyDown(79, isRepeat: false), .keyDown(89, isRepeat: false),
                .keyUp(79), .keyDown(89, isRepeat: true), .keyDown(79, isRepeat: false), .keyUp(79), .keyUp(89), .modifierChanged(keyCode: keyCode, flags: 0, isPressed: false),
            ])
        }
        observation.cancel()
    }

    private func press() {
        keybd_event(BYTE(VK_F18), 0, 0, 0)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        keybd_event(BYTE(VK_F18), 0, DWORD(KEYEVENTF_KEYUP), 0)
        for (key, scanCode, flags) in [(VK_UP, 0x48, KEYEVENTF_EXTENDEDKEY), (VK_RSHIFT, 0x36, 0)] {
            keybd_event(BYTE(key), BYTE(scanCode), DWORD(flags), 0)
            keybd_event(BYTE(key), BYTE(scanCode), DWORD(flags | KEYEVENTF_KEYUP), 0)
        }
        for (down, up, button) in [(MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP, 0), (MOUSEEVENTF_XDOWN, MOUSEEVENTF_XUP, XBUTTON1), (MOUSEEVENTF_XDOWN, MOUSEEVENTF_XUP, XBUTTON2)] {
            mouse_event(DWORD(down), 0, 0, DWORD(button), 0)
            mouse_event(DWORD(up), 0, 0, DWORD(button), 0)
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
    }
}

private final class WatchedShortcuts: WindowsHookHost {
    private let host = HostShortcuts()
    private(set) var installed = 0
    private(set) var thread: HANDLE?

    deinit { CloseHandle(thread) }

    func installHooks(_ receive: @escaping (WindowsHookEvent) -> Void) -> PlatformObservation? {
        installed += 1
        return host.installHooks { [self] event in
            if thread == nil { thread = OpenThread(DWORD(SYNCHRONIZE), false, GetCurrentThreadId()) }
            receive(event)
        }
    }

    func scanCode(forVirtualKey virtualKey: UInt32) -> UInt32 { host.scanCode(forVirtualKey: virtualKey) }
    func isKeyDown(_ virtualKey: UInt32) -> Bool { host.isKeyDown(virtualKey) }
}
#endif
