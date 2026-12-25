import Foundation
@testable import LoomAudio
import LoomSIMD
import LoomUI
import XCTest

private struct Seeded: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 32)
    }
}

private struct Phasor {
    var real = 0.0
    var imaginary = 0.0

    var size: Double { (real * real + imaginary * imaginary).squareRoot() }
    var angle: Double { atan2(imaginary, real) }

    static func / (a: Phasor, b: Phasor) -> Phasor {
        let scale = b.real * b.real + b.imaginary * b.imaginary
        let real = a.real * b.real + a.imaginary * b.imaginary
        let imaginary = a.imaginary * b.real - a.real * b.imaginary
        return Phasor(real: real / scale, imaginary: imaginary / scale)
    }
}

private enum RigidSphere {
    static func pressure(hertz: Double, incidence: Double) -> Phasor {
        let size = 2 * Double.pi * hertz * 0.0875 / 343
        let sine = sin(size) / size, cosine = cos(size) / size
        var bessel: [Double] = [sine, sine / size - cosine]
        var neumann: [Double] = [-cosine, -cosine / size - sine]
        var legendre = [1, cos(incidence)]
        let orders = Int(size) + 25
        for order in 1...orders {
            let odd = Double(2 * order + 1)
            bessel.append(odd / size * bessel[order] - bessel[order - 1])
            neumann.append(odd / size * neumann[order] - neumann[order - 1])
            let next = odd * cos(incidence) * legendre[order] - Double(order) * legendre[order - 1]
            legendre.append(next / Double(order + 1))
        }
        var sum = Phasor()
        for order in 0...orders {
            let fall = Double(order) / size
            let slope = Phasor(real: fall * bessel[order] - bessel[order + 1], imaginary: fall * neumann[order] - neumann[order + 1])
            let turns = [Phasor(real: 1), Phasor(imaginary: -1), Phasor(real: -1), Phasor(imaginary: 1)]
            let term = turns[order % 4] / slope
            let weight = Double(2 * order + 1) * legendre[order] / (size * size)
            sum.real += term.real * weight
            sum.imaginary += term.imaginary * weight
        }
        return sum
    }
}

private struct PlainEar {
    var past = [Float](repeating: 0, count: 64)
    var low: Float = 0
    var place: SIMD2<Float>
    var step = SIMD2<Float>.zero
    var goal: SIMD2<Float>

    init(_ place: SIMD2<Float>) { (self.place, goal) = (place, place) }

    mutating func glide(to next: SIMD2<Float>) { (goal, step) = (next, (next - place) * (1 / Float(LoomAudioBinaural.glideFrames))) }

    mutating func hear(_ sample: Float, stepsLeft: Int) -> Float {
        if stepsLeft > 0 { place = stepsLeft == 1 ? goal : place + step }
        past.append(sample)
        let whole = place.x.rounded(.up), t = whole - place.x, at = past.count - 1 - Int(whole)
        let inner: Float = (2 - t) * t - 1, early: Float = (3 * t - 5) * t * t, late: Float = (4 - 3 * t) * t + 1, outer: Float = (t - 1) * t * t
        let first: Float = past[at - 1] * (inner * t * 0.5), second: Float = past[at] * ((early + 2) * 0.5)
        let third: Float = past[at + 1] * (late * t * 0.5), fourth: Float = past[at + 2] * (outer * 0.5)
        let slope = LoomAudioBearing.soundSpeed / LoomAudioBearing.headRadius / Float(LoomAudioEngine.sampleRate)
        let heard = (first + second) + (third + fourth), change = (heard - low) * (slope / (1 + slope)), bass = low + change
        low = bass + change
        return bass + (heard - bass) * place.y
    }
}

final class AudioBinauralTests: XCTestCase {
    private typealias Ears = (left: [Float], right: [Float])

    private final class Stage {
        let mixer = LoomAudioMixer(offline: true)
        let graph: LoomAudioGraph
        let player: LoomAudioPlayer

        init(binaural: Bool = true, at position: SIMD3<Float> = SIMD3(0, 0, -1)) {
            graph = mixer.makeGraph()
            graph.attach()
            player = graph.makePlayer(.spatial)
            player.usesHRTF = binaural
            player.position = position
        }

        func play(_ clip: LoomAudioClip, loop: Bool = false) {
            player.load(clip, loop: loop, from: 0)
            player.play()
        }

        func render(_ frames: Int) -> Ears {
            _ = mixer.renderOffline(frames)
            let sound = mixer.rendered
            return ((0..<frames).map { sound[$0 * 2] }, (0..<frames).map { sound[$0 * 2 + 1] })
        }

        func listen(forward: SIMD3<Float>, up: SIMD3<Float> = SIMD3(0, 1, 0), from position: SIMD3<Float> = .zero) {
            graph.setListener(LoomAudioListener(position: position, forward: forward, up: up))
        }
    }

    private func place(_ degrees: Float, distance: Float = 1) -> SIMD3<Float> {
        let angle = degrees * .pi / 180
        return SIMD3(sin(angle), 0, -cos(angle)) * distance
    }

    private func tone(_ hertz: Double, seconds: Double = 1, rate: Int = 48000, channels: Int = 1) -> LoomAudioClip {
        let frames = Int(seconds * Double(rate))
        let samples = (0..<frames).map { 0.3 * Float(sin(2 * .pi * hertz * Double($0) / Double(rate))) }
        return LoomAudioClip(name: "tone", samples: channels == 1 ? samples : samples + samples, channels: channels, sourceRate: rate)
    }

    private func noise(_ frames: Int, seed: UInt64 = 5) -> LoomAudioClip {
        var random = Seeded(state: seed)
        return .mono(name: "noise", samples: (0..<frames).map { _ in .random(in: -0.4...0.4, using: &random) })
    }

    private func phasor(_ samples: [Float], _ hertz: Double) -> Phasor {
        var sum = Phasor()
        for (index, sample) in samples.enumerated() {
            let angle = 2 * .pi * hertz * Double(index) / 48000
            sum.real += Double(sample) * cos(angle)
            sum.imaginary += Double(sample) * sin(angle)
        }
        return sum
    }

    private func decibels(_ ratio: Double) -> Double { 20 * log10(ratio) }

    private func level(_ samples: [Float]) -> Float {
        (samples.reduce(0) { $0 + $1 * $1 } / Float(max(1, samples.count))).squareRoot()
    }

    private func steady(_ hertz: Double, at position: SIMD3<Float>, binaural: Bool = true) -> (left: Phasor, right: Phasor) {
        let stage = Stage(binaural: binaural, at: position)
        stage.play(tone(hertz))
        _ = stage.render(4800)
        let sound = stage.render(4800)
        return (phasor(sound.left, hertz), phasor(sound.right, hertz))
    }

    private func sharpest(_ sound: Ears, hertz: Double) -> Double {
        let bend = pow(2 * sin(.pi * hertz / 48000), 2)
        return [sound.left, sound.right].map { ear -> Double in
            var largest: Float = 0
            for index in 2..<ear.count {
                let change = ear[index] - 2 * ear[index - 1] + ear[index - 2]
                largest = max(largest, abs(change))
            }
            return Double(largest) / (Double(ear.map(abs).max() ?? 1) * bend)
        }.max() ?? 0
    }

    private func assertClose(_ a: Ears, _ b: Ears, accuracy: Float, _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(a.left.count, b.left.count, message, line: line)
        for (found, expected) in [(a.left, b.left), (a.right, b.right)] {
            let worst = zip(found, expected).map { abs($0 - $1) }.max() ?? 0
            XCTAssertLessThanOrEqual(worst, accuracy, message, line: line)
            XCTAssertGreaterThan(level(found), 0.001, message, line: line)
        }
    }

    func testBothEarsMatchAPlaneWaveAroundARigidSphere() {
        let quiet = steady(100, at: place(0)).right.size
        for degrees in [Float(0), 30, 45, 60, 90, -30, -60] {
            let side = Double(degrees) * .pi / 180, isAside = abs(degrees) == 90
            for hertz in [250.0, 500, 1000, 2000, 4000] {
                let heard = steady(hertz, at: place(degrees)), label = "\(degrees) degrees, \(hertz) Hz"
                let right = RigidSphere.pressure(hertz: hertz, incidence: .pi / 2 - side)
                let left = RigidSphere.pressure(hertz: hertz, incidence: .pi / 2 + side)
                let most: Double = hertz == 4000 ? (isAside ? 9.5 : 7) : (isAside ? 6 : 4.2)
                XCTAssertEqual(decibels(heard.right.size / quiet), decibels(right.size), accuracy: most, label)
                XCTAssertEqual(decibels(heard.left.size / quiet), decibels(left.size), accuracy: most, label)
                let turn = (heard.right / heard.left).angle - (right / left).angle
                let microseconds = atan2(sin(turn), cos(turn)) / (2 * .pi * hertz) * 1e6
                XCTAssertEqual(microseconds, 0, accuracy: isAside ? 85 : 50, label)
            }
        }
    }

    func testASoundBehindIsDarkerThanInFront() {
        for (hertz, least, most) in [(200.0, -0.3, 0.0), (4000, -4.5, -1.5), (12000, -6.5, -4.5)] {
            let front = steady(hertz, at: place(0)), back = steady(hertz, at: place(180))
            XCTAssertEqual(front.left.size, front.right.size, accuracy: front.left.size * 1e-3)
            XCTAssertEqual(back.left.size, back.right.size, accuracy: back.left.size * 1e-3)
            let loss = decibels(back.left.size / front.left.size)
            XCTAssertGreaterThanOrEqual(loss, least, "\(hertz)")
            XCTAssertLessThanOrEqual(loss, most, "\(hertz)")
        }
        let front = steady(300, at: place(0)), panned = steady(300, at: place(0), binaural: false)
        XCTAssertEqual(front.left.size, panned.left.size, accuracy: panned.left.size * 0.02)
    }

    func testATurnedListenerHearsTheSameAsAMovedSound() {
        let clip = noise(9600)
        let reference = Stage(at: place(70))
        reference.play(clip)
        let expected = reference.render(9600)
        let turned = Stage(at: SIMD3(3, 4, 5) + place(110))
        turned.listen(forward: SIMD3(2 * sin(.pi * 40 / 180), 0, -2 * cos(.pi * 40 / 180)), from: SIMD3(3, 4, 5))
        turned.play(clip)
        assertClose(turned.render(9600), expected, accuracy: 1e-4)
        let upsideDown = Stage(at: place(-70))
        upsideDown.listen(forward: SIMD3(0, 0, -1), up: SIMD3(0, -1, 0))
        upsideDown.play(clip)
        assertClose(upsideDown.render(9600), expected, accuracy: 1e-4)
        let lookingUp = Stage(at: SIMD3(sin(.pi * 70 / 180), cos(.pi * 70 / 180), 0))
        lookingUp.listen(forward: SIMD3(0, 1, 0), up: SIMD3(0, 0, 1))
        lookingUp.play(clip)
        assertClose(lookingUp.render(9600), expected, accuracy: 1e-4)
    }

    func testDistanceChangesOnlyTheLevelAndAsPanningDoes() {
        let clip = noise(4800)
        for (maximum, rolloff) in [(Float(60), Float(1)), (10, 2)] {
            func render(_ distance: Float, binaural: Bool) -> Ears {
                let stage = Stage(binaural: binaural, at: place(40, distance: distance))
                stage.graph.setDistance(maximum: maximum, rolloff: rolloff)
                stage.play(clip)
                return stage.render(4800)
            }
            let near = render(1, binaural: true), flat = level(render(1, binaural: false).right)
            for distance in [Float(0.2), 2, 4, 30, 500, 1e30] {
                let far = render(distance, binaural: true)
                let scale = distance == 1e30 ? 1 / (1 + rolloff * (maximum - 1)) : level(render(distance, binaural: false).right) / flat
                for (found, expected) in [(far.left, near.left), (far.right, near.right)] {
                    let worst = zip(found, expected).map { abs($0 - $1 * scale) }.max() ?? 1
                    XCTAssertLessThan(worst, 1e-4 * max(scale, 0.01), "\(distance)")
                }
            }
        }
    }

    func testClipsAtEveryRateSoundTheSame() {
        for channels in [1, 2] {
            var levels: [SIMD2<Float>] = []
            for rate in [22050, 44100, 48000, 96000] {
                let stage = Stage(at: place(60))
                stage.play(tone(1000, seconds: 0.5, rate: rate, channels: channels))
                _ = stage.render(2400)
                let sound = stage.render(19200)
                levels.append(SIMD2(level(sound.left), level(sound.right)))
                _ = stage.render(2600)
                XCTAssertEqual(level(stage.render(480).left), 0, accuracy: 1e-9)
            }
            for found in levels {
                XCTAssertEqual(found.x, levels[2].x, accuracy: levels[2].x * 0.02)
                XCTAssertEqual(found.y, levels[2].y, accuracy: levels[2].y * 0.02)
                XCTAssertGreaterThan(found.y, found.x * 1.5)
            }
        }
    }

    func testAJumpATurnAndAChangeOfModeDoNotClick() {
        let stage = Stage(at: place(90))
        stage.play(tone(1000, seconds: 3), loop: true)
        _ = stage.render(4800)
        let calm = sharpest(stage.render(4800), hertz: 1000)
        XCTAssertEqual(calm, 1, accuracy: 0.02)
        let changes: [(String, () -> Void)] = [
            ("jump", { stage.player.position = self.place(-90) }),
            ("front to back", { stage.player.position = self.place(0) }),
            ("turn", { stage.listen(forward: SIMD3(0, 0, 1)) }),
            ("panning", { stage.player.usesHRTF = false }),
            ("binaural", { stage.player.usesHRTF = true }),
        ]
        func across(_ before: Ears, _ after: Ears) -> Ears { (before.left.suffix(2) + after.left, before.right.suffix(2) + after.right) }
        for (name, change) in changes {
            let before = stage.render(4837)
            change()
            XCTAssertLessThan(sharpest(across(before, stage.render(9600)), hertz: 1000), 1.3, name)
        }
        let modes = [Stage(at: place(90)), Stage(at: place(-90)), Stage(binaural: false, at: place(90))]
        for mode in modes { mode.play(tone(1000, seconds: 3), loop: true) }
        let before = modes.map { $0.render(4837) }, after = modes.map { $0.render(9600) }
        for (from, to) in [(0, 1), (0, 2), (2, 0)] {
            XCTAssertGreaterThan(sharpest(across(before[from], after[to]), hertz: 1000), 4, "an instant change must be noticed")
        }
        let hiss = Stage(at: place(90))
        hiss.play(noise(48000), loop: true)
        _ = hiss.render(4800)
        hiss.player.position = place(-90)
        _ = hiss.render(LoomAudioBinaural.glideFrames + LoomAudioMixer.blockFrames)
        let settled = hiss.render(4800)
        let fresh = Stage(at: place(-90))
        fresh.play(noise(48000), loop: true)
        _ = fresh.render(4800 + LoomAudioBinaural.glideFrames + LoomAudioMixer.blockFrames)
        assertClose(settled, fresh.render(4800), accuracy: 1e-4)
    }

    func testLeavingBinauralGivesTheExactPanningAgain() {
        let clip = noise(48000), changed = Stage(at: place(25)), plain = Stage(binaural: false, at: place(25))
        changed.play(clip)
        plain.play(clip)
        _ = (changed.render(3000), plain.render(3000))
        changed.player.usesHRTF = false
        _ = (changed.render(3000), plain.render(3000))
        let (a, b) = (changed.render(3000), plain.render(3000))
        XCTAssertEqual(a.left, b.left)
        XCTAssertEqual(a.right, b.right)
        changed.player.usesHRTF = true
        _ = changed.render(100)
        changed.player.usesHRTF = false
        changed.player.usesHRTF = true
        _ = changed.render(3000)
        let whole = Stage(at: place(25))
        whole.play(clip)
        _ = whole.render(12100)
        assertClose(changed.render(3000), whole.render(3000), accuracy: 1e-4)
    }

    func testBlocksOfAnySizeGiveTheSameSound() {
        let clip = noise(5000), whole = Stage(at: place(50)), parts = Stage(at: place(50))
        whole.play(clip, loop: true)
        parts.play(clip, loop: true)
        let expected = whole.render(12000)
        var found: Ears = ([], [])
        var random = Seeded(state: 3)
        while found.left.count < 12000 {
            let count = min(12000 - found.left.count, [1, 7, 63, 64, 65, 512, 1000].randomElement(using: &random) ?? 1)
            let part = parts.render(count)
            found.left += part.left
            found.right += part.right
        }
        assertClose(found, expected, accuracy: 1e-6)
    }

    func testChangesStartOnTheSameFrameInBlocksOfAnySize() {
        let clip = noise(7000)
        func render(_ size: Int) -> Ears {
            let stage = Stage(binaural: false, at: place(50))
            stage.play(clip, loop: true)
            let changes: [() -> Void] = [
                { stage.player.usesHRTF = true },
                { stage.player.position = self.place(-80) },
                { stage.player.position = self.place(170, distance: 3) },
                { stage.player.usesHRTF = false },
                { stage.player.usesHRTF = true },
                { stage.player.usesHRTF = false },
                { stage.player.usesHRTF = true },
                { stage.listen(forward: SIMD3(1, 0, 0)) },
                {
                    stage.player.usesHRTF = false
                    stage.player.position = self.place(20)
                },
                {
                    stage.player.usesHRTF = true
                    stage.player.position = self.place(-130, distance: 2)
                },
            ]
            var found: Ears = ([], [])
            for (change, frames) in zip(changes, [300, 1500, 4000, 256, 90, 90, 600, 5000, 90, 3000]) {
                change()
                var left = frames
                while left > 0 {
                    let part = stage.render(min(size, left))
                    found.left += part.left
                    found.right += part.right
                    left -= size
                }
            }
            return found
        }
        let whole = render(512)
        for size in [64, 77, 1, 5000] {
            let parts = render(size)
            XCTAssertEqual(parts.left, whole.left, "\(size)")
            XCTAssertEqual(parts.right, whole.right, "\(size)")
        }
    }

    func testSilenceAfterASoundHasNoSubnormalNumbers() {
        for degrees in [Float(0), 37, 90, 180] {
            let stage = Stage(at: place(degrees))
            stage.play(.mono(name: "click", samples: [0.5] + [Float](repeating: 0, count: 9599)))
            let sound = stage.render(9600)
            XCTAssertEqual(sound.left.filter(\.isSubnormal).count, 0, "\(degrees)")
            XCTAssertEqual(sound.right.filter(\.isSubnormal).count, 0, "\(degrees)")
            XCTAssertLessThan(sound.left[1000...].map(abs).max() ?? 1, 1e-14)
        }
    }

    #if canImport(Darwin)
    func testTheFirstBlockAfterSwitchingKeepsNoNewMemory() {
        func blocks() -> Int {
            var statistics = malloc_statistics_t()
            malloc_zone_statistics(nil, &statistics)
            return Int(statistics.blocks_in_use)
        }
        let stages = (0..<300).map { _ in Stage(binaural: false, at: place(50)) }, clip = noise(4000)
        for stage in stages {
            stage.play(clip, loop: true)
            _ = stage.mixer.renderOffline(512)
            stage.player.usesHRTF = true
        }
        let before = blocks()
        for stage in stages { _ = stage.mixer.renderOffline(512) }
        XCTAssertLessThan(blocks() - before, 100)
    }
    #endif

    func testPauseLoopEndAndReuseKeepTheSoundWhole() {
        let fade = LoomAudioMixer.rampFrames, clip = noise(3000), looped = Stage(at: place(80)), unrolled = Stage(at: place(80))
        guard case let .floats(samples) = clip.storage else { return XCTFail("storage") }
        looped.play(clip, loop: true)
        unrolled.play(.mono(name: "long", samples: (0..<12000).map { samples[$0 % 3000] }))
        let first = looped.render(5000)
        looped.player.pause()
        XCTAssertEqual(level(Array(looped.render(700).right[fade...])), 0)
        looped.player.play()
        let second = looped.render(5000)
        let whole = unrolled.render(10000)
        assertClose(first, (Array(whole.left[..<5000]), Array(whole.right[..<5000])), accuracy: 1e-6)
        assertClose((Array(second.left[fade...]), Array(second.right[fade...])), (Array(whole.left[(5000 + fade)...]), Array(whole.right[(5000 + fade)...])), accuracy: 1e-6)
        looped.player.stop()
        XCTAssertEqual(level(Array(looped.render(700).right[fade...])), 0)

        looped.player.position = place(-20)
        looped.play(clip)
        let reused = looped.render(4000)
        let new = Stage(at: place(-20))
        new.play(clip)
        let expected = new.render(4000)
        XCTAssertEqual(reused.left, expected.left)
        XCTAssertEqual(reused.right, expected.right)

        let click = Stage(at: place(90))
        click.play(.mono(name: "click", samples: [Float](repeating: 0, count: 99) + [0.5]))
        let tail = click.render(400)
        XCTAssertEqual(tail.left.reduce(0, +), 0.5 * cos(.pi / 4), accuracy: 1e-3)
        XCTAssertEqual(tail.right.reduce(0, +), 0.5 * cos(.pi / 4), accuracy: 1e-3)
        XCTAssertEqual(level(Array(tail.left[230...])), 0, accuracy: 1e-6)
    }

    func testBrokenPositionsAndListenersStayFiniteAndRecover() {
        let clip = noise(4800), clean = Stage(at: place(30)), hurt = Stage(at: place(30))
        clean.play(clip, loop: true)
        hurt.play(clip, loop: true)
        let bad: [SIMD3<Float>] = [SIMD3(.nan, 0, 0), SIMD3(.infinity, 0, 0), SIMD3(0, -.infinity, .nan), SIMD3(repeating: .greatestFiniteMagnitude), .zero]
        for position in bad {
            hurt.player.position = position
            let sound = hurt.render(4800)
            XCTAssertTrue(sound.left.allSatisfy(\.isFinite) && sound.right.allSatisfy(\.isFinite), "\(position)")
            hurt.player.position = place(30)
            hurt.listen(forward: position, up: position, from: position)
            let turned = hurt.render(4800)
            XCTAssertTrue(turned.left.allSatisfy(\.isFinite) && turned.right.allSatisfy(\.isFinite), "\(position)")
            hurt.listen(forward: SIMD3(0, 0, -1))
            _ = hurt.render(9600)
        }
        _ = clean.render(4800 * 4 * bad.count)
        assertClose(hurt.render(4800), clean.render(4800), accuracy: 1e-4)
    }

    func testPanningKeepsEverySample() {
        var random = Seeded(state: 11)
        func vector(_ size: Float) -> SIMD3<Float> {
            SIMD3(.random(in: -size...size, using: &random), .random(in: -size...size, using: &random), .random(in: -size...size, using: &random))
        }
        for round in 0..<20 {
            let stage = Stage(binaural: false), clip = noise(6000, seed: UInt64(round))
            guard case let .floats(samples) = clip.storage else { return XCTFail("storage") }
            stage.play(clip)
            stage.graph.setDistance(maximum: 20, rolloff: 1.5)
            var ramps: (LoomAudioRamp, LoomAudioRamp)?
            for block in 0..<10 {
                let position = vector(12), eye = vector(3), forward = simd_normalize(vector(1)), up = SIMD3<Float>(0, 1, 0)
                let volume = Float.random(in: 0...1, using: &random)
                stage.player.position = position
                stage.player.volume = volume
                stage.listen(forward: forward, up: up, from: eye)
                let offset = position - eye, distance = simd_length(offset), right = simd_cross(forward, up)
                let side = simd_dot(offset, right) / (distance * simd_length(right))
                let angle = (min(1, max(-1, side)) + 1) * .pi / 4
                let falloff: Float = 1 + 1.5 * (min(max(distance, 1), 20) - 1)
                let gain: SIMD2<Float> = SIMD2(cos(angle), sin(angle)) / falloff * volume
                if ramps == nil { ramps = (LoomAudioRamp(gain.x), LoomAudioRamp(gain.y)) }
                ramps?.0.move(to: gain.x)
                ramps?.1.move(to: gain.y)
                let sound = stage.render(400)
                for index in 0..<400 {
                    let sample = samples[block * 400 + index]
                    XCTAssertEqual(sound.left[index], sample * (ramps?.0.next() ?? 0))
                    XCTAssertEqual(sound.right[index], sample * (ramps?.1.next() ?? 0))
                }
            }
        }
    }

    func testBothEarsGiveTheSamplesOfTheFormulas() {
        var random = Seeded(state: 11)
        let listener = LoomAudioListener(position: .zero, forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0))
        for _ in 0..<20 {
            func bearing() -> LoomAudioBearing { LoomAudioBearing(to: .random(in: -4...4, using: &random), from: listener) }
            let start = bearing(), slope = Float(tan(.pi * 4000 / Float(LoomAudioEngine.sampleRate))), pole = slope / (1 + slope)
            var head = LoomAudioBinaural(), left = PlainEar(start.left), right = PlainEar(start.right)
            var (rear, rearStep, rearGoal, low, stepsLeft) = (start.rear, Float(0), start.rear, Float(0), 0)
            var ramp = LoomAudioRamp(0.5), plainRamp = ramp
            head.reset(to: start, midway: false)
            for _ in 0..<30 {
                if Bool.random(using: &random) {
                    let next = bearing()
                    head.glide(to: next)
                    left.glide(to: next.left)
                    right.glide(to: next.right)
                    (rearGoal, rearStep, stepsLeft) = (next.rear, (next.rear - rear) * (1 / Float(LoomAudioBinaural.glideFrames)), LoomAudioBinaural.glideFrames)
                }
                let level = Float.random(in: 0...2, using: &random), count = Int.random(in: 1...LoomAudioMixer.blockFrames, using: &random)
                let read = Int.random(in: 0...count, using: &random), voice = (0..<LoomAudioMixer.blockFrames).map { _ in Float.random(in: -1...1, using: &random) }
                ramp.move(to: level)
                plainRamp.move(to: level)
                var block = LoomAudioBlock()
                head.mix(voice, read, count, gain: &ramp, into: &block)
                for index in 0..<count {
                    if stepsLeft > 0 { rear = stepsLeft == 1 ? rearGoal : rear + rearStep }
                    let sample = (index < read ? voice[index] : 0) + 1e-15, change = (sample - low) * pole, bass = low + change
                    low = bass + change
                    let shelved = bass + (sample - bass) * rear, gain = plainRamp.next()
                    XCTAssertEqual(block.left[index], left.hear(shelved, stepsLeft: stepsLeft) * gain)
                    XCTAssertEqual(block.right[index], right.hear(shelved, stepsLeft: stepsLeft) * gain)
                    stepsLeft = max(0, stepsLeft - 1)
                }
            }
        }
    }

    func testOnlySoundsInASceneTurnBinaural() {
        func render(binaural: Bool, in3D: Bool) -> [Float] {
            let mixer = LoomAudioMixer(offline: true), engine = LoomAudioEngine(offline: true, driver: mixer), session = LoomAudioSession(engine: engine)
            defer { session.close() }
            var settings = session.settings
            settings.hrtf = binaural
            settings.range = 100
            session.update(settings: settings)
            session.play(noise(4000), pitch: 1.2, at: SIMD3(2, 0, 0), spatial3D: in3D)
            session.play(noise(4000, seed: 9), pan: 0.3)
            session.playMusic(noise(4000, seed: 10), fade: 0)
            XCTAssertTrue(engine.pump(frames: 512))
            return mixer.rendered
        }
        XCTAssertEqual(render(binaural: true, in3D: false), render(binaural: false, in3D: false))
        XCTAssertNotEqual(render(binaural: true, in3D: true), render(binaural: false, in3D: true))
    }
}
