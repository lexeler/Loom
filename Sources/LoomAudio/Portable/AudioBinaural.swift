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
        hear(count, &gain, into: &block)
        gliding -= min(count, gliding)
        for index in 0..<Self.history { line[index] = line[index + count] }
    }

    private mutating func feed(_ voice: [Float], _ read: Int, _ count: Int) {
        let moving = min(count, gliding), heard = min(read, count)
        var (low, loss) = (rear.low, rear.now)
        precondition(heard <= voice.count && Self.history + count <= line.count)
        func pass(_ sample: Float) -> Float {
            let sample = sample + Self.inaudible
            let change = (sample - low) * Self.rearPole
            let bass = low + change
            low = bass + change
            return bass + (sample - bass) * loss
        }
        for index in 0..<moving {
            loss = index + 1 == gliding ? rear.goal : loss + rear.step
            line[Self.history &+ index] = pass(index < heard ? voice[index] : 0)
        }
        if moving < heard {
            for index in moving..<heard { line[Self.history &+ index] = pass(voice[index]) }
        }
        for index in max(moving, heard)..<count { line[Self.history &+ index] = pass(0) }
        (rear.low, rear.now) = (low.isFinite ? low : 0, loss)
    }

    private mutating func hear(_ count: Int, _ gain: inout LoomAudioRamp, into block: inout LoomAudioBlock) {
        precondition(count <= block.left.count && count <= block.right.count)
        var level = gain, low = SIMD2(left.low, right.low)
        var delay = SIMD2(left.now.x, right.now.x), shade = SIMD2(left.now.y, right.now.y)
        func pair(_ first: Int, _ second: Int) -> SIMD2<Float> { SIMD2(line[first], line[second]) }
        var taps = Taps(delay), a = SIMD2<Float>.zero, b = a, c = a
        func recall(at index: Int) {
            let first = Self.history + index - taps.left, second = Self.history + index - taps.right
            (a, b, c) = (pair(first - 1, second - 1), pair(first, second), pair(first + 1, second + 1))
        }
        @inline(__always)
        func add(at index: Int) {
            let next = Self.history &+ 2 &+ index, d = pair(next &- taps.left, next &- taps.right)
            let sample = taps.sample(a, b, c, d)
            (a, b, c) = (b, c, d)
            let change = (sample - low) * Self.shadowPole
            let bass = low + change
            low = bass + change
            let shaded: SIMD2<Float> = bass + (sample - bass) * shade
            let heard = shaded * level.next()
            block.left[index] += heard.x
            block.right[index] += heard.y
        }
        recall(at: 0)
        let moving = min(count, gliding), delayStep = SIMD2(left.step.x, right.step.x), shadeStep = SIMD2(left.step.y, right.step.y)
        for index in 0..<moving {
            let isLast = index + 1 == gliding, (first, second) = (taps.left, taps.right)
            delay = isLast ? SIMD2(left.goal.x, right.goal.x) : delay + delayStep
            shade = isLast ? SIMD2(left.goal.y, right.goal.y) : shade + shadeStep
            taps = Taps(delay)
            if taps.left != first || taps.right != second { recall(at: index) }
            add(at: index)
        }
        for index in moving..<count { add(at: index) }
        gain = level
        (left.low, right.low) = (low.x.isFinite ? low.x : 0, low.y.isFinite ? low.y : 0)
        (left.now, right.now) = (SIMD2(delay.x, shade.x), SIMD2(delay.y, shade.y))
    }

    private struct Taps {
        let left: Int
        let right: Int
        private let first, second, third, fourth: SIMD2<Float>

        @inline(__always)
        init(_ delay: SIMD2<Float>) {
            let whole = delay.rounded(.up)
            let t: SIMD2<Float> = whole - delay
            let inner: SIMD2<Float> = (2 - t) * t - 1
            let early: SIMD2<Float> = (3 * t - 5) * t * t
            let late: SIMD2<Float> = (4 - 3 * t) * t + 1
            let outer: SIMD2<Float> = (t - 1) * t * t
            first = inner * t * 0.5
            second = (early + 2) * 0.5
            third = late * t * 0.5
            fourth = outer * 0.5
            (left, right) = (Self.integer(whole.x), Self.integer(whole.y))
        }

        private static func integer(_ whole: Float) -> Int { Int((whole + 8_388_608).bitPattern & 0x7F_FFFF) }

        func sample(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, _ d: SIMD2<Float>) -> SIMD2<Float> {
            let early: SIMD2<Float> = a * first + b * second
            let late: SIMD2<Float> = c * third + d * fourth
            return early + late
        }
    }
}
