#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class SpeechTests: XCTestCase {
    private let host = HostSpeech()
    private let missing = WindowsSpeechEngine(token: #"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Speech\Recognizers\Tokens\loom-missing"#, attributes: [:])

    func testThePlatformOffersTheInstalledRecognizers() {
        let speech = WindowsPlatform(FakeOwner()).speech
        let engines = host.engines()
        XCTAssertTrue(speech is WindowsSpeech)
        XCTAssertEqual(speech.isSupported, engines.contains { $0.attributes["Dictation"] != nil })
        XCTAssertEqual(Set(engines.map(\.token)).count, engines.count)
        for engine in engines { XCTAssertNotNil(engine.attributes["Language"], engine.token) }
    }

    func testLanguagesHaveTheNamesOfWindows() {
        XCTAssertEqual([0x409, 0x804, 0x9, 0xFFF1].map(host.localeName), ["en-US", "zh-CN", "en", nil])
    }

    func testAMissingRecognizerEndsOnceWithAnError() throws {
        let ended = expectation(description: "end")
        let stream = try XCTUnwrap(host.open(missing, sampleRate: 16_000) {
            XCTAssertEqual($0.kind, WindowsSpeechEventKind.endOfStream.rawValue)
            XCTAssertLessThan($0.status, 0)
            ended.fulfill()
        })
        stream.write([1])
        stream.finish()
        wait(for: [ended], timeout: 10)
        stream.write([1])
        stream.close()
        stream.close()
    }

    func testNothingArrivesAfterClosing() throws {
        for _ in 0..<50 {
            var isClosed = false
            let stream = try XCTUnwrap(host.open(missing, sampleRate: 16_000) { _ in XCTAssertFalse(isClosed) })
            stream.close()
            isClosed = true
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
    }

    func testASpokenSentence() throws {
        guard let file = ProcessInfo.processInfo.environment["LOOM_SPEECH_SMOKE"] else { throw XCTSkip() }
        let bytes = [UInt8](try Data(contentsOf: URL(fileURLWithPath: file)))
        let samples = stride(from: 0, to: bytes.count - 1, by: 2).map { Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32_768 }
        let speech = WindowsPlatform(FakeOwner()).speech
        var made: PlatformSpeechRecognizer?
        speech.makeRecognizer(locale: "en-US", requiresOnDevice: true, punctuates: { true }) { made = $0 }
        let recognizer = try XCTUnwrap(made), cancelled = recognizer.makeTask(sampleRate: 16_000), task = recognizer.makeTask(sampleRate: 16_000)
        var partial: [String] = [], phrases: [String] = []
        let ended = expectation(description: "end")
        cancelled.start { XCTFail("\($0)") }
        task.start {
            XCTAssertTrue(Thread.isMainThread)
            switch $0 {
            case let .transcript(text, _, isFinal): if isFinal { phrases.append(text) } else { partial.append(text) }
            case let .ended(reason):
                XCTAssertEqual(reason, .stopped)
                ended.fulfill()
            }
        }
        for start in stride(from: 0, to: samples.count, by: 1_600) {
            let part = Array(samples[start..<min(start + 1_600, samples.count)])
            cancelled.append(part)
            task.append(part)
        }
        cancelled.cancel()
        task.endAudio()
        wait(for: [ended], timeout: 60)
        XCTAssertFalse(partial.isEmpty)
        XCTAssertTrue(phrases.joined(separator: " ").lowercased().contains("good morning"), "\(phrases)")
    }
}
#endif
