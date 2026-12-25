#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class AudioTests: XCTestCase {
    private let audio = WindowsPlatform(FakeOwner()).audio

    func testTheOutputDeviceTakesTheSamplesOfThePlayer() throws {
        XCTAssertTrue(audio is WindowsAudio)
        let source = SilentSamples(), format = PlatformPCMFormat(sampleRate: 48_000, channels: 2)
        guard let output = audio.makeOutput(format, speed: 1, gain: 0, source: source) else { throw XCTSkip("this computer has no sound output") }
        defer { output.close() }
        XCTAssertFalse(output.isRunning)
        XCTAssertTrue(output.start())
        wait(for: [source.played], timeout: 10)
        XCTAssertTrue(output.isRunning)
        output.stop()
        XCTAssertFalse(output.isRunning)
    }

    func testTheDefaultOutputIsWatchedUntilItIsCancelled() throws {
        try XCTUnwrap(audio.observeDefaultOutput {}).cancel()
    }
}

private final class SilentSamples: PlatformPCMSource {
    let played = XCTestExpectation(description: "more buffers than the device holds at once")

    init() {
        played.expectedFulfillmentCount = 12
        played.assertForOverFulfill = false
    }

    func render(into bytes: inout [UInt8], count: Int) -> Int {
        for index in 0..<count { bytes[index] = 0 }
        played.fulfill()
        return count
    }
}
#endif
