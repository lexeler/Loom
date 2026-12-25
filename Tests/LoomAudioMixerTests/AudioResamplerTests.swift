import Foundation
@testable import LoomAudio
import XCTest

final class AudioResamplerTests: XCTestCase {
    private func tone(_ hertz: Double, rate: Int, frames: Int, channels: Int = 1) -> LoomAudioClip {
        let turn = 2 * Double.pi * hertz / Double(rate)
        let samples = (0..<frames).map { index -> Float in Float(0.5 * sin(turn * Double(index))) }
        return LoomAudioClip(name: "tone", samples: channels == 1 ? samples : samples + samples, channels: channels, sourceRate: rate)
    }

    private func play(_ clip: LoomAudioClip, kind: LoomAudioVoiceKind = .spatial, loop: Bool = false, pitch: Float = 1, frames: Int = 12000,
                      hrtf: Bool = false, changing: ((Int) -> Float)? = nil) -> [Float] {
        let mixer = LoomAudioMixer(offline: true), graph = mixer.makeGraph(), player = graph.makePlayer(kind)
        graph.attach()
        player.usesHRTF = hrtf
        player.rate = pitch
        player.load(clip, loop: loop, from: 0)
        player.play()
        var heard: [Float] = []
        while heard.count < frames {
            if let changing { player.rate = changing(heard.count) }
            _ = mixer.renderOffline(480)
            heard += stride(from: 0, to: 960, by: 2).map { mixer.rendered[$0] }
        }
        let gain = kind == .spatial ? Float(2).squareRoot() : 1
        return heard.map { $0 * gain }
    }

    private func split(_ sound: [Float], hertz: Double) -> (level: Double, wrong: Double) {
        let part = sound[2400..<12000], turn = 2 * Double.pi * hertz / 48000
        var (a, b, cross, x, y) = (0.0, 0.0, 0.0, 0.0, 0.0)
        for (index, sample) in part.enumerated() {
            let (s, c) = (sin(turn * Double(index)), cos(turn * Double(index)))
            a += s * s
            b += c * c
            cross += s * c
            x += Double(sample) * s
            y += Double(sample) * c
        }
        let whole = a * b - cross * cross
        let (sine, cosine) = ((x * b - y * cross) / whole, (y * a - x * cross) / whole)
        var rest = 0.0
        for (index, sample) in part.enumerated() {
            let wanted = sine * sin(turn * Double(index)) + cosine * cos(turn * Double(index))
            rest += (Double(sample) - wanted) * (Double(sample) - wanted)
        }
        return (decibels((sine * sine + cosine * cosine).squareRoot()), decibels((rest * 2 / Double(part.count)).squareRoot()))
    }

    private func decibels(_ level: Double) -> Double { 20 * log10(level / 0.5 + 1e-9) }

    func testTonesKeepTheirLevelAndShapeAtEveryRate() {
        for (rate, hertz) in [(8000, 1000.0), (8000, 2700), (11025, 3700), (22050, 7500), (44100, 1000), (44100, 5000), (44100, 10000), (44100, 15000),
                              (96000, 5000), (96000, 15000)] {
            for channels in [1, 2] {
                for kind in [LoomAudioVoiceKind.stereo, .spatial, .music] {
                    let heard = split(play(tone(hertz, rate: rate, frames: rate / 2, channels: channels), kind: kind), hertz: hertz)
                    XCTAssertEqual(heard.level, 0, accuracy: 0.05, "\(hertz) Hz at \(rate)")
                    XCTAssertLessThan(heard.wrong, -80, "\(hertz) Hz at \(rate)")
                }
            }
        }
    }

    func testAPitchedToneKeepsItsLevelAndShape() {
        for (hertz, pitch) in [(1000.0, Float(0.25)), (15000, 0.9), (10000, 1.1), (10000, 1.5), (7500, 2), (3500, 4)] {
            let heard = split(play(tone(hertz, rate: 48000, frames: 60000), pitch: pitch), hertz: hertz * Double(pitch))
            XCTAssertEqual(heard.level, 0, accuracy: 0.1, "\(hertz) Hz, pitch \(pitch)")
            XCTAssertLessThan(heard.wrong, -75, "\(hertz) Hz, pitch \(pitch)")
        }
    }

    func testNothingThatFoldsBelowTwentyKilohertzIsHeard() {
        let clips = [(96000, Float(1)), (48000, 1.3), (48000, 1.5), (48000, 2), (48000, 3.3), (48000, 4), (96000, 1.1), (96000, 2), (176_400, 1), (192_000, 4)]
        for (rate, pitch) in clips {
            for landing in [28000.0, 28500, 31000, 40000, 47000, 63000, 76500] {
                let hertz = landing / Double(pitch)
                guard hertz < Double(rate) / 2 else { continue }
                let sound = play(tone(hertz, rate: rate, frames: Int(6500 * Double(rate) / 48000 * Double(pitch))), pitch: pitch, frames: 6000)
                XCTAssertLessThan(decibels(Double(sound[2400..<6000].map(abs).max() ?? 1)), -80, "\(landing) Hz from \(rate), pitch \(pitch)")
            }
        }
    }

    func testTheFilterIsNeverWiderThanTheStepNeeds() {
        for index in 0...400 {
            let step = exp2(Double(index) / 100), filter = LoomAudioFilter.filter(for: step), stretch = exp2(Double(filter.number) / LoomAudioFilter.stepsPerOctave)
            XCTAssertGreaterThanOrEqual(stretch * LoomAudioFilter.nearlyOne, step)
            XCTAssertLessThan(stretch, step * 1.1)
            XCTAssertLessThanOrEqual(filter.half, LoomAudioFilter.reach)
        }
        XCTAssertEqual(LoomAudioFilter.step(4, rate: 100), 16)
        XCTAssertEqual(LoomAudioFilter.step(4, rate: .infinity), 4)
    }

    func testARisingPitchLeavesOutWhatWouldFoldFromItsFirstFrame() {
        for (hertz, slow, fast) in [(16000.0, Float(1), Float(2)), (16000, 0.5, 2), (9000, 1.1, 3.5)] {
            let clip = tone(hertz, rate: 48000, frames: 48000)
            let sound = play(clip, pitch: slow, frames: 4800) { $0 < 480 ? slow : fast }
            XCTAssertLessThan(decibels(Double(sound[480..<4800].map(abs).max() ?? 1)), -80, "\(hertz) Hz, pitch \(slow) to \(fast)")
        }
    }

    func testAPitchThatRisesWhileItFallsLeavesOutWhatWouldFold() {
        let sound = play(tone(9000, rate: 48000, frames: 48000), pitch: 2.5, frames: 4800) { [2.5, 1, 3.5][min(2, $0 / 480)] }
        XCTAssertLessThan(decibels(Double(sound[960..<4800].map(abs).max() ?? 1)), -80)
    }

    func testATinyPitchKeepsHighTones() {
        for pitch in [Float(0.998), 1.00001, 1.001, 1.0025] {
            let heard = split(play(tone(17000, rate: 48000, frames: 13000), pitch: pitch), hertz: 17000 * Double(pitch))
            XCTAssertEqual(heard.level, 0, accuracy: 0.05, "\(pitch)")
        }
    }

    func testBothChannelsOfAConvertedClipStayApart() {
        let low = tone(1000, rate: 44100, frames: 30000), high = tone(5000, rate: 44100, frames: 30000)
        guard case let .floats(left) = low.storage, case let .floats(right) = high.storage else { return XCTFail("storage") }
        let mixer = LoomAudioMixer(offline: true), graph = mixer.makeGraph(), player = graph.makePlayer(.stereo)
        graph.attach()
        player.load(LoomAudioClip(name: "both", samples: left + right, channels: 2, sourceRate: 44100), loop: false, from: 0)
        player.play()
        _ = mixer.renderOffline(12000)
        for (side, hertz) in [(0, 1000.0), (1, 5000)] {
            let heard = split(stride(from: side, to: 24000, by: 2).map { mixer.rendered[$0] }, hertz: hertz)
            XCTAssertEqual(heard.level, 0, accuracy: 0.01)
            XCTAssertLessThan(heard.wrong, -80)
        }
    }

    func testAConvertedClipStartsExactlyWhereItIsAsked() {
        for kind in [LoomAudioVoiceKind.stereo, .spatial] {
            let mixer = LoomAudioMixer(offline: true), graph = mixer.makeGraph(), player = graph.makePlayer(kind)
            let clip = tone(3000, rate: 44100, frames: 20000)
            graph.attach()
            player.load(clip, loop: false, from: 0)
            player.play()
            _ = mixer.renderOffline(9600)
            let whole = mixer.rendered
            player.stop()
            _ = mixer.renderOffline(600)
            player.load(clip, loop: false, from: 0.1)
            player.play()
            _ = mixer.renderOffline(4800)
            for (heard, wanted) in zip(mixer.rendered, whole[9600...]) { XCTAssertEqual(heard, wanted, accuracy: 1e-5) }
        }
    }

    func testAMovingPitchFollowsTheToneWithoutClicks() {
        for (hertz, slow, fast) in [(300.0, 0.25, 4.0), (3000, 0.5, 2.5), (9000, 0.8, 1.6)] {
            let rate = { (frame: Int) in Float(slow + (fast - slow) * (0.5 - 0.5 * cos(Double(frame) / 4000))) }
            let sound = play(tone(hertz, rate: 48000, frames: 48000 * 2), pitch: rate(0), frames: 24000, changing: rate)
            var (place, largest) = (0.0, 0.0)
            for (index, sample) in sound.enumerated() {
                let wanted = 0.5 * sin(2 * Double.pi * hertz * place / 48000)
                if index > 100 { largest = max(largest, abs(Double(sample) - wanted)) }
                place += Double(rate(index / 480 * 480))
            }
            XCTAssertLessThan(decibels(largest), -70, "\(hertz) Hz")
        }
    }

    func testLoopsOfEveryLengthHaveNoSeam() {
        for (frames, turns) in [(5, 1.0), (7, 2), (64, 5), (441, 10), (1151, 100), (5000, 700)] {
            for (rate, pitch) in [(44100, Float(1)), (22050, 1), (96000, 1), (48000, 1.7), (44100, 3)] {
                let hertz = turns / Double(frames) * Double(rate), out = hertz * Double(pitch)
                guard out < 15000, hertz < 0.33 * Double(rate) else { continue }
                let heard = split(play(tone(hertz, rate: rate, frames: frames), loop: true, pitch: pitch), hertz: out)
                XCTAssertEqual(heard.level, 0, accuracy: 0.1, "\(frames) frames at \(rate), pitch \(pitch)")
                XCTAssertLessThan(heard.wrong, -75, "\(frames) frames at \(rate), pitch \(pitch)")
            }
        }
    }

    func testAClipEndsWhereItsLengthSays() {
        for rate in [8000, 11025, 22050, 44100, 96000] {
            for pitch in [Float(0.5), 1, 1.5, 4] {
                let clip = LoomAudioClip(name: "level", samples: [Float](repeating: 0.5, count: rate / 20), channels: 1, sourceRate: rate)
                let sound = play(clip, pitch: pitch), length = Double(rate / 20) / Double(rate) * 48000 / Double(pitch)
                XCTAssertEqual(Double(1 + (sound.lastIndex { $0 != 0 } ?? 0)), length, accuracy: 1.5, "\(rate) Hz, pitch \(pitch)")
                XCTAssertEqual(sound[Int(length) / 2], 0.5, accuracy: 1e-5)
            }
        }
    }

    func testABinauralVoiceReadsTheSameFilter() {
        let heard = split(play(tone(10000, rate: 44100, frames: 30000), hrtf: true), hertz: 10000)
        XCTAssertLessThan(heard.wrong - heard.level, -80)
    }

    func testBrokenAndExtremeRatesStayInRange() {
        let clip = LoomAudioClip(name: "fast", samples: [Float](repeating: 0.5, count: 5000), channels: 1, sourceRate: 768_000)
        for pitch in [Float.nan, .infinity, -1, 0, 1e-9, 4, 1e9] {
            XCTAssertTrue(play(clip, loop: true, pitch: pitch, frames: 4800).allSatisfy { abs($0) <= 1.5 }, "\(pitch)")
        }
    }
}
