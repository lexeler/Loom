import Foundation
import LoomSIMD
import LoomUI

struct LoomAudioBearing {
    static let headRadius: Float = 0.0875
    static let soundSpeed: Float = 343
    static let least: Float = 0.1
    static let darkest: Float = 150 * .pi / 180
    static let rearLoss: Float = 0.5
    static let headFrames = headRadius / soundSpeed * Float(LoomAudioEngine.sampleRate)
    static let leadFrames: Float = 14
    static let ahead = LoomAudioBearing(to: .zero, from: LoomAudioListener(position: .zero, forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0)))

    let left: SIMD2<Float>
    let right: SIMD2<Float>
    let rear: Float
    let distance: Float
    var gain: Float = 1

    init(to offset: SIMD3<Float>, from listener: LoomAudioListener) {
        let reach = max(abs(offset.x), abs(offset.y), abs(offset.z))
        let isPlaced = offset.x.isFinite && offset.y.isFinite && offset.z.isFinite && reach > 0
        let scaled = isPlaced ? offset / reach : .zero
        let length = simd_length(scaled)
        distance = isPlaced ? reach * length : (reach.isInfinite ? .infinity : 0)
        let heading = distance > 1e-4 && isPlaced ? scaled / length : .zero
        let side = Self.share(of: heading, along: simd_cross(listener.forward, listener.up))
        let ahead = Self.share(of: heading, along: listener.forward)
        left = Self.ear(acos(-side))
        right = Self.ear(acos(side))
        rear = 1 - Self.rearLoss * max(0, -ahead)
    }

    private static func share(of heading: SIMD3<Float>, along axis: SIMD3<Float>) -> Float {
        let length = simd_length(axis)
        guard length > 1e-6, length.isFinite else { return 0 }
        return min(1, max(-1, simd_dot(heading, axis) / length))
    }

    private static func ear(_ angle: Float) -> SIMD2<Float> { SIMD2(delay(angle), shadow(angle)) }

    static func delay(_ angle: Float) -> Float {
        let path = angle < .pi / 2 ? -cos(angle) : angle - .pi / 2
        return leadFrames + headFrames * path
    }

    static func shadow(_ angle: Float) -> Float {
        let middle = 1 + least / 2, swing = 1 - least / 2
        return middle + swing * cos(angle / darkest * .pi)
    }
}

struct LoomAudioBinaural {
    static let history = 64
    static let ringFrames = 400
    static let glideFrames = 2048
    static let bytes = (history + LoomAudioMixer.blockFrames) * 4
    private static let shadowPole = pole(LoomAudioBearing.soundSpeed / LoomAudioBearing.headRadius / Float(LoomAudioEngine.sampleRate))
    private static let rearPole = pole(tan(.pi * 4000 / Float(LoomAudioEngine.sampleRate)))
    private static let inaudible: Float = 1e-15

    private struct Glide<Value> {
        var now: Value
        var step: Value
        var goal: Value
        var low: Float = 0
    }

    private var line = [Float](repeating: 0, count: history + LoomAudioMixer.blockFrames)
    private var left = Glide(now: LoomAudioBearing.ahead.left, step: .zero, goal: LoomAudioBearing.ahead.left)
    private var right = Glide(now: LoomAudioBearing.ahead.right, step: .zero, goal: LoomAudioBearing.ahead.right)
    private var rear = Glide(now: LoomAudioBearing.ahead.rear, step: 0, goal: LoomAudioBearing.ahead.rear)
    private var gliding = 0
    private var quiet = 0
    private var needsPast = false

    private static func pole(_ slope: Float) -> Float { slope / (1 + slope) }

    var isRinging: Bool { quiet < Self.ringFrames }

    mutating func reset(to bearing: LoomAudioBearing, midway: Bool) {
        remember(0)
        (gliding, quiet, needsPast) = (0, 0, midway)
        (left.now, left.goal) = (bearing.left, bearing.left)
        (right.now, right.goal) = (bearing.right, bearing.right)
        (rear.now, rear.goal) = (bearing.rear, bearing.rear)
    }

    private mutating func remember(_ sample: Float) {
        for index in line.indices { line[index] = sample }
        (left.low, right.low, rear.low) = (sample, sample, sample)
    }

    mutating func glide(to bearing: LoomAudioBearing) {
        guard bearing.left != left.goal || bearing.rear != rear.goal else { return }
        let part = 1 / Float(Self.glideFrames)
        gliding = Self.glideFrames
        (left.goal, right.goal, rear.goal) = (bearing.left, bearing.right, bearing.rear)
        left.step = (left.goal - left.now) * part
        right.step = (right.goal - right.now) * part
        rear.step = (rear.goal - rear.now) * part
    }

    mutating func mix(_ voice: [Float], _ read: Int, _ count: Int, gain: inout LoomAudioRamp, into block: inout LoomAudioBlock) {
        quiet = read > 0 ? 0 : min(Self.ringFrames, quiet + count)
        if needsPast, read > 0 {
            remember(voice[0])
            needsPast = false
        }
        feed(voice, read, count)
        var other = gain
        var (leftEar, rightEar) = (left, right)
        hear(count, &leftEar, &gain, to: &block.left)
        hear(count, &rightEar, &other, to: &block.right)
        (left, right) = (leftEar, rightEar)
        gliding -= min(count, gliding)
        for index in 0..<Self.history { line[index] = line[index + count] }
    }

    private mutating func feed(_ voice: [Float], _ read: Int, _ count: Int) {
        var (low, loss) = (rear.low, rear.now)
        for index in 0..<count {
            if index < gliding { loss = index + 1 == gliding ? rear.goal : loss + rear.step }
            let sample = (index < read ? voice[index] : 0) + Self.inaudible
            let change = (sample - low) * Self.rearPole
            let bass = low + change
            low = bass + change
            line[Self.history + index] = bass + (sample - bass) * loss
        }
        (rear.low, rear.now) = (low.isFinite ? low : 0, loss)
    }

    private func hear(_ count: Int, _ side: inout Glide<SIMD2<Float>>, _ gain: inout LoomAudioRamp, to ear: inout [Float]) {
        var (low, place, level) = (side.low, side.now, gain)
        var (whole, weights) = Self.taps(place.x)
        for index in 0..<count {
            if index < gliding {
                place = index + 1 == gliding ? side.goal : place + side.step
                (whole, weights) = Self.taps(place.x)
            }
            let at = Self.history + index - whole
            let taps = SIMD4(line[at - 1], line[at], line[at + 1], line[at + 2]) * weights
            let sample = (taps.x + taps.y) + (taps.z + taps.w)
            let change = (sample - low) * Self.shadowPole
            let bass = low + change
            low = bass + change
            ear[index] += (bass + (sample - bass) * place.y) * level.next()
        }
        gain = level
        (side.low, side.now) = (low.isFinite ? low : 0, place)
    }

    private static func taps(_ delay: Float) -> (Int, SIMD4<Float>) {
        let whole = delay.rounded(.up)
        let t = whole - delay
        let first = ((2 - t) * t - 1) * t * 0.5
        let second = ((3 * t - 5) * t * t + 2) * 0.5
        let third = ((4 - 3 * t) * t + 1) * t * 0.5
        let fourth = (t - 1) * t * t * 0.5
        return (Int(whole), SIMD4(first, second, third, fourth))
    }
}
