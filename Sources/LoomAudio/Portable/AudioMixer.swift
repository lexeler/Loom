import Foundation
import LoomCore
import LoomSIMD
import LoomUI

public protocol LoomAudioDevice: AnyObject {
    var isRendering: Bool { get }
    func start() -> Bool
    func pause()
}

public final class LoomAudioMixer: LoomAudioDriver {
    static let rampFrames = 256
    static let blockFrames = 512

    public static var makeDevice: ((LoomAudioMixer) -> LoomAudioDevice?)?

    let offline: Bool
    var reconfigured: (() -> Void)?
    var resumed: (() -> Void)?
    private(set) var isRunning = false
    private(set) var rendered: [Float] = []
    private var device: LoomAudioDevice?
    private let lock = NSLock()
    private var graphs: [LoomAudioMixerGraph] = []
    private var mixed = LoomAudioBlock()

    init(offline: Bool) {
        self.offline = offline
    }

    var failed: Bool { false }

    func makeGraph() -> LoomAudioGraph { LoomAudioMixerGraph(self) }

    func start() -> Bool {
        if !offline {
            if device == nil { device = Self.makeDevice?(self) }
            guard device?.start() == true else { return false }
        }
        isRunning = true
        return true
    }

    func pause() {
        isRunning = false
        device?.pause()
    }

    func stop() {
        pause()
        device = nil
    }

    func isRendering() -> Bool { isRunning && (offline || device?.isRendering == true) }

    func renderOffline(_ frames: Int) -> Int? {
        if rendered.count != frames * 2 { rendered = [Float](repeating: 0, count: frames * 2) }
        render(into: &rendered)
        return frames
    }

    public func deviceLost() {
        isRunning = false
        device = nil
        reconfigured?()
    }

    public func render(into output: inout [Float]) {
        lock.lock()
        defer { lock.unlock() }
        for index in output.indices { output[index] = 0 }
        let frames = output.count / 2
        for start in stride(from: 0, to: frames, by: Self.blockFrames) {
            let count = min(Self.blockFrames, frames - start)
            mixed.clear(count)
            var isSilent = true
            for graph in graphs where graph.mix(into: &mixed, count) { isSilent = false }
            if !isSilent { mixed.write(count, to: &output, at: start * 2) }
        }
    }

    func add(_ graph: LoomAudioMixerGraph) {
        locked { graphs.append(graph) }
    }

    func remove(_ graph: LoomAudioMixerGraph) {
        locked { graphs.removeAll { $0 === graph } }
    }

    func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

struct LoomAudioBlock {
    var left = [Float](repeating: 0, count: LoomAudioMixer.blockFrames)
    var right = [Float](repeating: 0, count: LoomAudioMixer.blockFrames)

    mutating func clear(_ count: Int) {
        for index in 0..<count { left[index] = 0 }
        for index in 0..<count { right[index] = 0 }
    }

    mutating func add(_ voice: LoomAudioBlock, _ count: Int, left leftGain: inout LoomAudioRamp, right rightGain: inout LoomAudioRamp) {
        Self.add(voice.left, count, &leftGain, to: &left)
        Self.add(voice.right, count, &rightGain, to: &right)
    }

    mutating func blend(_ count: Int, _ effects: LoomAudioBlock, _ effect: inout LoomAudioRamp, _ music: LoomAudioBlock, _ song: inout LoomAudioRamp,
                        _ master: inout LoomAudioRamp) {
        let ramping = min(count, max(master.framesLeft, effect.framesLeft, song.framesLeft))
        var (effectNow, songNow, masterNow) = (effect, song, master)
        for index in 0..<ramping {
            let (effect, song, master) = (effectNow.next(), songNow.next(), masterNow.next())
            left[index] = (effects.left[index] * effect + music.left[index] * song) * master
            right[index] = (effects.right[index] * effect + music.right[index] * song) * master
        }
        (effect, song, master) = (effectNow, songNow, masterNow)
        Self.blend(ramping..<count, effects.left, effect.current, music.left, song.current, master.current, into: &left)
        Self.blend(ramping..<count, effects.right, effect.current, music.right, song.current, master.current, into: &right)
    }

    mutating func add(_ block: LoomAudioBlock, _ count: Int) {
        for index in 0..<count { left[index] += block.left[index] }
        for index in 0..<count { right[index] += block.right[index] }
    }

    private static func blend(_ range: Range<Int>, _ effects: [Float], _ effect: Float, _ music: [Float], _ song: Float, _ master: Float,
                              into block: inout [Float]) {
        for index in range { block[index] = (effects[index] * effect + music[index] * song) * master }
    }

    func write(_ count: Int, to output: inout [Float], at start: Int) {
        var place = start
        for index in 0..<count {
            output[place] = min(1, max(-1, left[index]))
            output[place &+ 1] = min(1, max(-1, right[index]))
            place &+= 2
        }
    }

    private static func add(_ voice: [Float], _ count: Int, _ gain: inout LoomAudioRamp, to block: inout [Float]) {
        let ramping = min(count, gain.framesLeft)
        var now = gain
        for index in 0..<ramping { block[index] += voice[index] * now.next() }
        gain = now
        let level = gain.current
        for index in ramping..<count { block[index] += voice[index] * level }
    }
}

struct LoomAudioRamp {
    private(set) var current: Float
    private var target: Float
    private var step: Float = 0
    private var left = 0

    init(_ value: Float) {
        current = value
        target = value
    }

    mutating func move(to value: Float) {
        guard value != target else { return }
        target = value
        left = LoomAudioMixer.rampFrames
        step = (value - current) / Float(left)
    }

    mutating func jump(to value: Float) {
        self = LoomAudioRamp(value)
    }

    mutating func next() -> Float {
        guard left > 0 else { return current }
        left -= 1
        current = left == 0 ? target : current + step
        return current
    }

    var framesLeft: Int { left }
    var isSilent: Bool { left == 0 && current == 0 }
    var isFinite: Bool { current.isFinite && target.isFinite && step.isFinite }

    mutating func skip(_ frames: Int) {
        for _ in 0..<min(frames, left) { _ = next() }
    }
}

final class LoomAudioMixerGraph: LoomAudioGraph {
    private unowned let mixer: LoomAudioMixer
    private var players: [LoomAudioMixerPlayer] = []
    private var master = LoomAudioRamp(1)
    private var effects = LoomAudioRamp(1)
    private var music = LoomAudioRamp(1)
    private var maximumDistance: Float = 60
    private var rolloff: Float = 1
    private var listener = LoomAudioListener(position: .zero, forward: SIMD3(0, 0, -1), up: SIMD3(0, 1, 0))
    private var effectsBlock = LoomAudioBlock()
    private var musicBlock = LoomAudioBlock()
    private var voice = LoomAudioBlock()

    init(_ mixer: LoomAudioMixer) {
        self.mixer = mixer
    }

    func locked<T>(_ body: () -> T) -> T { mixer.locked(body) }

    func attach() { mixer.add(self) }

    func detach() {
        mixer.remove(self)
        locked {
            for player in players { player.isAttached = false }
            players.removeAll()
        }
    }

    func setVolumes(master: Float, effects: Float, music: Float) {
        locked {
            self.master.move(to: master)
            self.effects.move(to: effects)
            self.music.move(to: music)
        }
    }

    func setDistance(maximum: Float, rolloff: Float) {
        locked { (maximumDistance, self.rolloff) = (maximum, rolloff) }
    }

    func setListener(_ listener: LoomAudioListener) {
        locked { self.listener = listener }
    }

    func makePlayer(_ kind: LoomAudioVoiceKind) -> LoomAudioPlayer {
        let player = LoomAudioMixerPlayer(kind, graph: self)
        locked { players.append(player) }
        return player
    }

    func mix(into block: inout LoomAudioBlock, _ count: Int) -> Bool {
        let hasEffects = mix(music: false, into: &effectsBlock, count)
        let hasMusic = mix(music: true, into: &musicBlock, count)
        guard hasEffects || hasMusic || !(master.isFinite && effects.isFinite && music.isFinite) else {
            master.skip(count)
            effects.skip(count)
            music.skip(count)
            return false
        }
        voice.blend(count, effectsBlock, &effects, musicBlock, &music, &master)
        block.add(voice, count)
        return true
    }

    private func mix(music: Bool, into block: inout LoomAudioBlock, _ count: Int) -> Bool {
        block.clear(count)
        var used = false
        for player in players where player.isAudible && (player.kind == .music) == music {
            if player.mix(into: &block, count, voice: &voice, gains: music ? SIMD2(1, 1) : gains(for: player),
                          bearing: player.isBinaural ? bearing(for: player) : nil) { used = true }
        }
        return used
    }

    private func gains(for player: LoomAudioMixerPlayer) -> SIMD2<Float> {
        guard player.kind == .spatial else { return Self.balance(player.panned) }
        let offset = player.placed - listener.position
        let distance = simd_length(offset)
        guard distance > 1e-4 else { return Self.equalPower(0) }
        let right = simd_cross(listener.forward, listener.up)
        let length = simd_length(right)
        let side = length > 1e-6 ? simd_dot(offset, right) / (distance * length) : 0
        return Self.equalPower(side) / falloff(distance)
    }

    private func falloff(_ distance: Float) -> Float {
        let reach = min(max(distance, 1), max(1, maximumDistance))
        return 1 + rolloff * (reach - 1)
    }

    private func bearing(for player: LoomAudioMixerPlayer) -> LoomAudioBearing {
        var bearing = LoomAudioBearing(to: player.placed - listener.position, from: listener)
        let gain = Self.equalPower(0).x / falloff(bearing.distance)
        bearing.gain = gain.isFinite ? gain : 0
        return bearing
    }

    static func balance(_ pan: Float) -> SIMD2<Float> { SIMD2(min(1, 1 - pan), min(1, 1 + pan)) }

    static func equalPower(_ side: Float) -> SIMD2<Float> {
        let angle = (min(1, max(-1, side)) + 1) * .pi / 4
        return SIMD2(cos(angle), sin(angle))
    }
}

final class LoomAudioMixerPlayer: LoomAudioPlayer {
    let kind: LoomAudioVoiceKind
    var isAttached = true
    private unowned let graph: LoomAudioMixerGraph
    private var reader: LoomAudioReader?
    private var playing = false
    private var level: Float = 1
    private var speed: Float = 1
    private var left = LoomAudioRamp(0)
    private var right = LoomAudioRamp(0)
    private var fresh = true
    fileprivate private(set) var isBinaural = false
    private var head: LoomAudioBinaural?
    private var presence = LoomAudioRamp(0)
    private var headTurns = false
    fileprivate private(set) var panned: Float = 0
    fileprivate private(set) var placed = SIMD3<Float>.zero

    init(_ kind: LoomAudioVoiceKind, graph: LoomAudioMixerGraph) {
        self.kind = kind
        self.graph = graph
    }

    var volume: Float {
        get { graph.locked { level } }
        set { graph.locked { level = newValue } }
    }

    var pan: Float {
        get { graph.locked { panned } }
        set { graph.locked { panned = newValue } }
    }

    var rate: Float {
        get { graph.locked { speed } }
        set { graph.locked { speed = newValue } }
    }

    var position: SIMD3<Float> {
        get { graph.locked { placed } }
        set { graph.locked { placed = newValue } }
    }

    var usesHRTF: Bool {
        get { graph.locked { isBinaural } }
        set {
            guard kind == .spatial, newValue != usesHRTF else { return }
            var made = newValue ? LoomAudioBinaural() : nil
            graph.locked {
                isBinaural = newValue
                if head == nil { swap(&head, &made) }
            }
        }
    }

    var isPlaying: Bool { graph.locked { playing } }
    var bufferBytes: Int { graph.locked { (reader?.bufferBytes ?? 0) + (head == nil ? 0 : LoomAudioBinaural.bytes) } }

    func load(_ clip: LoomAudioClip, loop: Bool, from offset: Double) {
        let made = LoomAudioReader(clip, loop: loop, from: offset, mono: kind == .spatial)
        graph.locked {
            reader = made
            playing = false
            fresh = true
        }
    }

    func play() { graph.locked { playing = true } }
    func pause() { graph.locked { playing = false } }

    func stop() {
        graph.locked {
            playing = false
            reader = nil
        }
    }

    func service() {}

    fileprivate var isAudible: Bool { playing && reader != nil }

    fileprivate func mix(into block: inout LoomAudioBlock, _ count: Int, voice: inout LoomAudioBlock, gains: SIMD2<Float>,
                         bearing: LoomAudioBearing?) -> Bool {
        guard playing, var reader = self.reader else { return false }
        self.reader = nil
        defer { self.reader = reader }
        if bearing != nil || headTurns { turnHead(bearing) }
        let target = bearing != nil ? .zero : gains * level
        if fresh {
            left.jump(to: target.x)
            right.jump(to: target.y)
            fresh = false
        } else {
            left.move(to: target.x)
            right.move(to: target.y)
        }
        let step = Double(kind == .spatial ? speed : 1)
        let read = reader.read(count, rate: step, into: &voice)
        guard headTurns else {
            block.add(voice, read, left: &left, right: &right)
            return read > 0
        }
        if !(left.isSilent && right.isSilent) { block.add(voice, read, left: &left, right: &right) }
        return hear(voice.left, read, count, into: &block) || read > 0
    }

    private func turnHead(_ bearing: LoomAudioBearing?) {
        if let bearing, fresh || !headTurns {
            head?.reset(to: bearing, midway: !fresh)
            presence.jump(to: 0)
            headTurns = true
        } else if let bearing {
            head?.glide(to: bearing)
        }
        let target = (bearing?.gain ?? 0) * level
        if fresh { presence.jump(to: target) } else { presence.move(to: target) }
    }

    private func hear(_ voice: [Float], _ read: Int, _ count: Int, into block: inout LoomAudioBlock) -> Bool {
        guard var head else { return false }
        self.head = nil
        defer {
            self.head = head
            headTurns = isBinaural || !presence.isSilent
        }
        guard read > 0 || head.isRinging else { return false }
        head.mix(voice, read, count, gain: &presence, into: &block)
        return true
    }
}

struct LoomAudioReader {
    static let chunk = 1024

    private let clip: LoomAudioClip
    private let mono: Bool
    private let ratio: Double
    private var fraction = 0.0
    private var head: LoomAudioReadHead
    private var scratch: [[Float]]
    private var position = 1
    private var filled = 1
    private var end = Int.max

    init(_ clip: LoomAudioClip, loop: Bool, from offset: Double, mono: Bool) {
        self.clip = clip
        self.mono = mono && clip.channels > 1
        ratio = Double(clip.sourceRate) / LoomAudioEngine.sampleRate
        head = LoomAudioReadHead(clip, loop: loop, from: offset)
        scratch = [[Float]](repeating: [Float](repeating: 0, count: Self.chunk), count: clip.channels)
        fill()
        if loop {
            for channel in scratch.indices { scratch[channel][0] = scratch[channel][1] }
        }
    }

    var bufferBytes: Int { scratch.count * Self.chunk * 4 }

    mutating func read(_ count: Int, rate: Double, into voice: inout LoomAudioBlock) -> Int {
        let step = ratio * rate
        var done = 0
        while done < count {
            settle()
            guard position < end else { break }
            if step == 1, fraction == 0 {
                let run = min(count - done, min(filled, end) - position)
                copy(run, into: &voice, at: done)
                position += run
                done += run
            } else {
                done += resample(count - done, step: step, into: &voice, at: done)
            }
        }
        return done
    }

    private func copy(_ count: Int, into voice: inout LoomAudioBlock, at start: Int) {
        let source = position..<(position + count), target = start..<(start + count)
        voice.left.replaceSubrange(target, with: scratch[0][source])
        voice.right.replaceSubrange(target, with: scratch[scratch.count - 1][source])
        guard mono else { return }
        for index in target { voice.left[index] = (voice.left[index] + voice.right[index]) * 0.5 }
        voice.right.replaceSubrange(target, with: voice.left[target])
    }

    private mutating func resample(_ count: Int, step: Double, into voice: inout LoomAudioBlock, at start: Int) -> Int {
        let (first, second, mono) = (scratch[0], scratch[scratch.count - 1], mono)
        func frame(_ index: Int) -> SIMD4<Float> {
            let (left, right) = (first[index], second[index])
            return mono ? SIMD4((left + right) * 0.5, (left + right) * 0.5, 0, 0) : SIMD4(left, right, 0, 0)
        }
        var (position, fraction) = (position, fraction)
        defer { (self.position, self.fraction) = (position, fraction) }
        let last = min(filled - 2, end)
        var (a, b, c, d) = (frame(position - 1), frame(position), frame(position + 1), frame(position + 2))
        for index in 0..<count {
            guard position < last else { return index }
            let t = Float(fraction)
            var value = b
            if t != 0 {
                let first = (c - a) * 0.5
                let second = a - b * 2.5 + c * 2 - d * 0.5
                let third = (d - a) * 0.5 + (b - c) * 1.5
                value += ((third * t + second) * t + first) * t
            }
            voice.left[start &+ index] = value.x
            voice.right[start &+ index] = value.y
            fraction += step
            while fraction >= 1, position < last {
                fraction -= 1
                position += 1
                if position < last { (a, b, c, d) = (b, c, d, frame(position + 2)) }
            }
        }
        return count
    }

    private mutating func settle() {
        while position < end {
            if position + 2 >= filled {
                refill()
            } else if fraction >= 1 {
                fraction -= 1
                position += 1
            } else {
                return
            }
        }
    }

    private mutating func refill() {
        let dropped = position - 1
        for channel in scratch.indices {
            for index in dropped..<filled { scratch[channel][index - dropped] = scratch[channel][index] }
        }
        position = 1
        filled -= dropped
        if end != .max { end -= dropped }
        fill()
    }

    private static func repeatLast(_ frames: Int, in samples: inout [Float], from start: Int) {
        for index in start..<samples.count { samples[index] = samples[index - frames] }
    }

    private mutating func fill() {
        while filled < Self.chunk {
            guard let part = head.take(Self.chunk - filled) else {
                end = min(end, filled)
                for channel in scratch.indices {
                    for index in filled..<Self.chunk { scratch[channel][index] = 0 }
                }
                filled = Self.chunk
                return
            }
            for channel in scratch.indices {
                clip.read(channel: channel, from: part.lowerBound, count: part.count, into: &scratch[channel], at: filled)
            }
            filled += part.count
            let rest = Self.chunk - filled
            guard rest > 0, part.count == head.frames, head.loops else { continue }
            for channel in scratch.indices { Self.repeatLast(part.count, in: &scratch[channel], from: filled) }
            head.pass(rest)
            filled = Self.chunk
        }
    }
}
