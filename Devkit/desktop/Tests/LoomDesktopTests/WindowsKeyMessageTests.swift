#if os(Windows)
import Foundation
@testable import LoomDesktop
import WindowsClipboard
import WinSDK
import XCTest

final class WindowsKeyMessageTests: XCTestCase {
    private var window: HWND!

    override func setUpWithError() throws {
        try super.setUpWithError()
        window = try XCTUnwrap(CreateWindowExW(0, Array("STATIC".utf16) + [0], nil, 0, 0, 0, 0, 0, HWND(bitPattern: -3), nil, nil, nil))
        let ring = RunLoopAlarm.ring, capturing = GlassHost.capturing, window = window
        (RunLoopAlarm.ring, GlassHost.capturing) = ({}, false)
        addTeardownBlock {
            (RunLoopAlarm.ring, GlassHost.capturing) = (ring, capturing)
            DestroyWindow(window)
        }
    }

    private func press() {
        PostMessageW(window, UINT(WM_KEYDOWN), WPARAM(VK_BACK), 1)
        for unit in "👍é".utf16 { PostMessageW(window, UINT(WM_CHAR), WPARAM(unit), 1) }
    }

    private var pressed: [[WPARAM]] {
        [WM_KEYDOWN, WM_CHAR].map { kind in
            var found: [WPARAM] = [], message = MSG()
            while PeekMessageW(&message, window, UINT(kind), UINT(kind), UINT(PM_REMOVE)) { found.append(message.wParam) }
            return found
        }
    }

    private let expected = [[WPARAM(VK_BACK)], "👍é".utf16.map { WPARAM($0) }]

    func testTheRunLoopLeavesWaitingKeysToTheWindow() {
        var done = 0
        DispatchQueue.main.async { done += 1 }
        press()
        for _ in 0 ..< 8 { RunLoopAlarm.attend(WindowsPlatform.drain) }
        XCTAssertEqual(pressed, expected)
        XCTAssertEqual(done, 0)
        for _ in 0 ..< 8 where done == 0 { RunLoopAlarm.attend(WindowsPlatform.drain) }
        XCTAssertEqual(done, 1)
    }

    func testAKeyPressedDuringTheWorkStaysToo() {
        var done = 0
        DispatchQueue.main.async {
            self.press()
            done += 1
        }
        for _ in 0 ..< 8 { RunLoopAlarm.attend(WindowsPlatform.drain) }
        XCTAssertEqual(done, 1)
        XCTAssertEqual(pressed, expected)
    }
}
#endif
