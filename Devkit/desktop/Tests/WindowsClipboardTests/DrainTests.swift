#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import WinSDK
import XCTest
@testable import WindowsClipboard

final class DrainTests: XCTestCase {
    func testAQuitAndTheWorkOutliveTheDrain() {
        for posted in [0, 1, 5] {
            for _ in 0..<20 {
                for _ in 0..<posted { PostThreadMessageW(GetCurrentThreadId(), UINT(WM_APP), 0, 0) }
                PostQuitMessage(7)
                var worked = false
                DispatchQueue.main.async { worked = true }
                WindowsPlatform.drain()
                XCTAssertTrue(worked, "\(posted) messages before the quit")
                var message = MSG()
                XCTAssertTrue(PeekMessageW(&message, nil, UINT(WM_QUIT), UINT(WM_QUIT), UINT(PM_REMOVE)), "\(posted) messages before the quit")
                XCTAssertEqual(message.wParam, 7, "\(posted) messages before the quit")
            }
        }
    }

    func testADrainWithoutAQuitPostsNone() {
        WindowsPlatform.drain()
        var message = MSG()
        XCTAssertFalse(PeekMessageW(&message, nil, UINT(WM_QUIT), UINT(WM_QUIT), UINT(PM_REMOVE)))
    }
}
#endif
