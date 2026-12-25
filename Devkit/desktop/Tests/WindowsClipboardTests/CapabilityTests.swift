#if LOOM_PLATFORM_SERVICES
import Foundation
import HostInput
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard
#if os(Windows)
import CLoomHost
#endif

final class CapabilityTests: XCTestCase {
    func testEveryQuestionGetsItsOwnAnswerOnce() {
        let replies = HostReplies<String>()
        var answers: [String] = []
        let first = replies.add { answers.append("first " + $0) }
        let second = replies.add { answers.append("second " + $0) }
        XCTAssertNotEqual(first, second)
        replies.answer(second, "a")
        replies.answer(second, "b")
        replies.answer(first, "c")
        XCTAssertEqual(answers, ["second a", "first c"])
    }

    func testARemovedQuestionGetsNoAnswerAndAnAnswerMayAskAgain() {
        let replies = HostReplies<Int>()
        var answers: [Int] = []
        let removed = replies.add { answers.append($0) }
        XCTAssertNotNil(replies.remove(removed))
        XCTAssertNil(replies.remove(removed))
        replies.answer(removed, 1)
        XCTAssertEqual(answers, [])
        var next: UInt32?
        let id = replies.add { value in
            answers.append(value)
            next = replies.add { answers.append($0) }
        }
        replies.answer(id, 2)
        replies.answer(id, 3)
        XCTAssertEqual(answers, [2])
        next.map { replies.answer($0, 4) }
        XCTAssertEqual(answers, [2, 4])
    }

    #if os(Windows)
    func testThePlatformUsesTheSettingsOfWindows() {
        let saved = Platform.current
        defer { Platform.install(saved) }
        WindowsPlatform.install()
        XCTAssertTrue(Platform.current.location is WindowsLocation)
        XCTAssertTrue(Platform.current.capturePermissions is WindowsCapturePermissions)
        for device in [PlatformCaptureDevice.audio, .video] { XCTAssertNotNil(HostCapture().access(to: device)) }
        XCTAssertNotNil(HostLocation().capabilityAccess())
    }

    func testAPlaceKeepsOnlyWhatWindowsKnows() {
        let unknown = Double.nan
        let place = LoomPlace(failure: 0, latitude: 1, longitude: 2, accuracy: 3, altitude: 4, altitude_accuracy: unknown, heading: unknown, speed: 5, time: 6)
        XCTAssertEqual(HostLocation.reply(place), .reading(WindowsLocationReading(latitude: 1, longitude: 2, accuracy: 3, altitude: 4, speed: 5, universalTime: 6)))
        var failed = place
        failed.failure = WindowsLocation.accessDenied
        XCTAssertEqual(HostLocation.reply(failed), .failed(code: WindowsLocation.accessDenied))
    }
    #endif
}
#endif
