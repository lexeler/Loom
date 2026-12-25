import Foundation
@testable import LoomAudio
import XCTest

private final class WaitingOutput: LoomAudioDevice {
    var isRendering = false
    func start() -> Bool { true }
    func pause() {}
}

final class AudioStopTests: XCTestCase {
    private let mixer = LoomAudioMixer(offline: true)
    private lazy var engine = LoomAudioEngine(offline: true, driver: mixer)
    private lazy var session = LoomAudioSession(engine: engine)

    private func clip(_ seconds: Double, _ name: String = "clip") -> LoomAudioClip {
        .mono(name: name, samples: [Float](repeating: 0.5, count: Int(seconds * LoomAudioEngine.sampleRate)))
    }

    @discardableResult private func render(_ seconds: Double) -> Float {
        var peak: Float = 0
        var remaining = Int(seconds * LoomAudioEngine.sampleRate)
        while remaining > 0 {
            let count = min(LoomAudioEngine.offlineChunk, remaining)
            XCTAssertTrue(engine.pump(frames: count))
            for index in 0..<(count * 2) { peak = max(peak, abs(mixer.rendered[index])) }
            session.update()
            remaining -= count
        }
        return peak
    }

    func testMusicFadingOutStopsAtOnce() {
        session.playMusic(clip(1), fade: 0)
        render(0.2)
        session.stopMusic(fade: 10)
        XCTAssertGreaterThan(render(0.1), 0.4)
        session.stopMusic(fade: 0)
        XCTAssertEqual(session.musicVolumes, [0, 0])
        render(0.1)
        XCTAssertEqual(render(0.1), 0)
    }

    func testMusicFadingOutTakesAShorterFade() {
        session.playMusic(clip(1), fade: 0)
        session.stopMusic(fade: 10)
        render(0.1)
        session.stopMusic(fade: 0.2)
        render(0.4)
        XCTAssertEqual(render(0.1), 0)
    }

    func testRepeatedStopsDoNotProlongAMusicFade() {
        session.playMusic(clip(1), fade: 0)
        for _ in 0..<10 {
            session.stopMusic(fade: 0.5)
            render(0.1)
        }
        XCTAssertEqual(render(0.1), 0)
    }

    func testPausingAfterASoundEndedKeepsItEnded() {
        session.play(clip(0.1))
        render(0.5)
        XCTAssertFalse(session.isPlaying("clip"))
        session.setUserPaused(true)
        XCTAssertFalse(session.isPlaying("clip"))
        XCTAssertEqual(session.activeVoices, 0)
    }

    func testMusicThatEndedBeforeAPausePlaysAgain() {
        let music = clip(0.1, "music")
        session.playMusic(music, fade: 0, loop: false)
        XCTAssertTrue(engine.pump(frames: 24000))
        session.setUserPaused(true)
        session.playMusic(music, fade: 0, loop: false)
        session.setUserPaused(false)
        XCTAssertGreaterThan(render(0.05), 0.4)
        XCTAssertEqual(session.currentMusic, "music")
    }

    func testALongFadeEndsWithTheSound() {
        session.play(clip(0.1))
        render(0.02)
        session.stop(key: "clip", fade: 5)
        render(1)
        XCTAssertFalse(session.isPlaying("clip"))
        XCTAssertFalse(session.voices.contains { $0.active })
        XCTAssertFalse(session.needsUpdates)
    }

    func testMusicThatEndedDuringItsFadeStaysEndedAfterAPause() {
        session.playMusic(clip(0.1), fade: 0, loop: false)
        session.stopMusic(fade: 5)
        XCTAssertTrue(engine.pump(frames: 24000))
        session.setUserPaused(true)
        XCTAssertFalse(session.decks.contains { $0.active })
        session.setUserPaused(false)
        XCTAssertEqual(render(0.1), 0)
    }

    func testMusicThatEndedDuringItsFadeOutReachesSilence() {
        session.playMusic(clip(0.1), fade: 0, loop: false)
        session.stopMusic(fade: 1)
        render(1.2)
        XCTAssertEqual(session.musicVolumes, [0, 0])
        XCTAssertFalse(session.needsUpdates)
    }

    func testASecondLongerFadeKeepsTheSound() {
        session.play(clip(2), key: "loop", loop: true)
        render(0.1)
        session.stop(key: "loop", fade: 0.2)
        render(0.05)
        session.stop(key: "loop", fade: 2)
        render(0.5)
        XCTAssertGreaterThan(render(0.1), 0.1)
        XCTAssertTrue(session.isPlaying("loop"))
        render(2)
        XCTAssertEqual(session.activeVoices, 0)
    }

    func testAPitchChangeDuringAFadeMovesTheEnd() {
        session.play(clip(0.4), key: "low", pitch: 1, pitched: true)
        render(0.1)
        session.stop(key: "low", fade: 2)
        session.set(key: "low", volume: nil, pitch: 0.5)
        render(0.35)
        session.reapIdle()
        XCTAssertTrue(session.isPlaying("low"))
        XCTAssertGreaterThan(render(0.05), 0.1)
    }

    func testMusicThatEndedDuringItsFadeInLeavesNothingToUpdate() {
        session.playMusic(clip(0.1), fade: 10, loop: false)
        XCTAssertTrue(engine.pump(frames: 24000))
        session.setUserPaused(true)
        session.stopMusic(fade: 0)
        session.setUserPaused(false)
        XCTAssertFalse(session.needsUpdates)
        XCTAssertFalse(session.needsOutput)
    }

    func testMusicWhoseFadeEndedBeforeAPauseStaysSilent() {
        session.playMusic(clip(1), fade: 0)
        session.stopMusic(fade: 0.1)
        XCTAssertTrue(engine.pump(frames: 9600))
        session.setUserPaused(true)
        session.setUserPaused(false)
        XCTAssertFalse(session.decks.contains { $0.active })
        XCTAssertTrue(engine.pump(frames: 480))
        XCTAssertEqual(mixer.rendered[(LoomAudioMixer.rampFrames * 2)..<960].map(abs).max(), 0)
    }

    func testAnOutgoingTrackThatEndedBeforeAPauseStaysEnded() {
        session.playMusic(clip(0.1, "short"), fade: 0, loop: false)
        session.playMusic(clip(1, "long"), fade: 2)
        render(0.5)
        session.setUserPaused(true)
        session.setUserPaused(false)
        XCTAssertEqual(session.decks.filter(\.active).map { $0.clip?.name }, ["long"])
        XCTAssertEqual(session.currentMusic, "long")
    }

    func testPitchUpdatesDoNotProlongASound() {
        session.play(clip(0.1), key: "tone", pitched: true)
        for step in 0..<20 {
            session.set(key: "tone", volume: nil, pitch: step % 2 == 0 ? 1.01 : 1)
            render(0.02)
        }
        XCTAssertFalse(session.isPlaying("tone"))
    }

    func testALongerStopDuringAPauseKeepsTheRunningFade() {
        session.playMusic(clip(1), fade: 0)
        session.stopMusic(fade: 1)
        render(0.2)
        session.setUserPaused(true)
        render(0.5)
        session.stopMusic(fade: 5)
        session.setUserPaused(false)
        XCTAssertGreaterThan(render(0.1), 0.3)
        render(0.8)
        XCTAssertEqual(render(0.1), 0)
    }

    func testAFixedPitchSoundPlaysToItsEnd() {
        session.play(clip(0.4), pitch: 2, pitched: false)
        render(0.3)
        session.reapIdle()
        XCTAssertTrue(session.isPlaying("clip"))
        XCTAssertGreaterThan(render(0.05), 0.4)
    }

    private func waitForTheOutput(_ body: (LoomAudioSession, LoomAudioMixer) -> Void) {
        let output = WaitingOutput()
        LoomAudioMixer.makeDevice = { _ in output }
        defer { LoomAudioMixer.makeDevice = nil }
        let mixer = LoomAudioMixer(offline: false)
        let session = LoomAudioSession(engine: LoomAudioEngine(offline: false, driver: mixer))
        defer { session.close() }
        func playing() -> [String] {
            (session.voices + session.decks).filter(\.player.isPlaying).compactMap { $0.clip?.name }
        }
        session.play(clip(0.1, "shot"))
        session.playMusic(clip(0.1, "song"), fade: 0, loop: false)
        body(session, mixer)
        output.isRendering = true
        let limit = Date(timeIntervalSinceNow: 2)
        while playing().isEmpty, Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)) }
        XCTAssertEqual(playing(), ["shot", "song"])
    }

    func testAPauseKeepsSoundsThatStillWaitForTheOutput() {
        waitForTheOutput { session, _ in
            Thread.sleep(forTimeInterval: 0.3)
            session.setUserPaused(true)
            session.setUserPaused(false)
        }
    }

    func testAFadeKeepsSoundsThatStillWaitForTheOutput() {
        waitForTheOutput { session, _ in
            session.stop(key: "shot", fade: 5)
            session.stopMusic(fade: 5)
            Thread.sleep(forTimeInterval: 0.3)
            session.update()
        }
    }

    func testALostOutputKeepsFadingSoundsThatStillWait() {
        waitForTheOutput { session, mixer in
            session.stop(key: "shot", fade: 5)
            Thread.sleep(forTimeInterval: 0.3)
            mixer.deviceLost()
        }
    }

    func testAPitchChangeDuringTheWaitCoversTheWholeSound() {
        waitForTheOutput { session, _ in
            session.play(clip(0.4, "tone"), key: "tone", pitched: true)
            session.stop(key: "tone", fade: 5)
            Thread.sleep(forTimeInterval: 0.3)
            session.set(key: "tone", volume: nil, pitch: 0.5)
            let tone = session.voices.first { $0.key == "tone" }
            XCTAssertEqual((tone?.ends ?? 0) - session.engine.now, 0.85, accuracy: 0.05)
            session.stop(key: "tone", fade: 0)
        }
    }
}
