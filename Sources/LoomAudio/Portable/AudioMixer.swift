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
            if !isRunning { locked { for graph in graphs { graph.interrupt() } } }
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
        for graph in locked({ graphs }) { graph.sweepNow() }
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

    @inline(never)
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

    mutating func end(over frames: Int) {
        (target, left, step) = (0, frames, -current / Float(frames))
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
    private var sweeping: (() -> Void)?

    init(_ mixer: LoomAudioMixer) {
        self.mixer = mixer
    }

    deinit { sweeping?() }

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

    fileprivate func interrupt() {
        for player in players { player.interrupt() }
    }

    fileprivate func sweepLater() {
        guard sweeping == nil else { return }
        sweeping = mixer.offline ? {} : LoomAudioTimers.shared.schedule(after: 0.25) { [weak self] in self?.sweep() }
    }

    fileprivate func sweepNow() {
        if sweeping != nil { sweep() }
    }

    private func sweep() {
        sweeping = nil
        let isSilent = !mixer.offline && !mixer.isRendering()
        var isDone = true
        for player in locked({ players }) where !player.sweep(all: isSilent) { isDone = false }
        if !isDone { sweepLater() }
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
            if player.finish(into: &block, count, voice: &voice) { used = true }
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
    private var sound: LoomAudioSound?
    private var endings: [LoomAudioSound] = []
    private var rest: LoomAudioRest?
    private var playing = false
    private var level: Float = 1
    private var speed: Float = 1
    fileprivate private(set) var isBinaural = false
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
        set {
            guard kind == .spatial, let ratio = graph.locked({ sound?.reader.ratio }) else { return graph.locked { speed = newValue } }
            let pace = LoomAudioPace(ratio, rate: newValue)
            graph.locked {
                speed = newValue
                sound?.pace = pace
            }
        }
    }

    var position: SIMD3<Float> {
        get { graph.locked { placed } }
        set { graph.locked { placed = newValue } }
    }

    var usesHRTF: Bool {
        get { graph.locked { isBinaural } }
        set {
            guard kind == .spatial, newValue != usesHRTF else { return }
            let made = newValue ? LoomAudioBinaural() : nil
            graph.locked {
                isBinaural = newValue
                if sound?.head == nil { sound?.head = made }
            }
        }
    }

    var isPlaying: Bool { graph.locked { playing } }
    var bufferBytes: Int { graph.locked { endings.reduce(sound?.bytes ?? 0) { $0 + $1.bytes } } }

    func load(_ clip: LoomAudioClip, loop: Bool, from offset: Double) {
        let head = LoomAudioReadHead(clip, loop: loop, from: offset)
        rest = nil
        leave(for: make(LoomAudioRest(clip: clip, head: head, fraction: 0)), rises: offset > 0)
    }

    func play() {
        var made = rest.map(make)
        made?.rises = true
        rest = nil
        graph.locked {
            if made != nil { swap(&sound, &made) }
            playing = true
        }
    }

    func pause() { leave(for: nil, pausing: true) }

    func stop() {
        rest = nil
        leave(for: nil)
    }

    private func make(_ rest: LoomAudioRest) -> LoomAudioSound {
        let reader = LoomAudioReader(rest, mono: kind == .spatial), (rate, usesHead) = graph.locked { (speed, isBinaural) }
        return LoomAudioSound(reader: reader, pace: LoomAudioPace(reader.ratio, rate: kind == .spatial ? rate : 1),
                              head: usesHead ? LoomAudioBinaural() : nil)
    }

    private func leave(for next: LoomAudioSound?, rises: Bool = false, pausing: Bool = false) {
        _ = sweep(all: false)
        var next = next
        let isEnding = graph.locked { () -> Bool in
            if playing, var last = sound, !last.isFresh {
                if pausing { rest = last.reader.rest }
                sound = nil
                last.end()
                endings.append(last)
            }
            playing = false
            next?.rises = rises && !endings.isEmpty
            if !pausing { swap(&sound, &next) }
            return !endings.isEmpty
        }
        if isEnding { graph.sweepLater() }
    }

    fileprivate func sweep(all: Bool) -> Bool {
        let (gone, isDone) = graph.locked { () -> ([LoomAudioSound], Bool) in
            let gone = endings.filter { all || $0.isOver }
            endings.removeAll { all || $0.isOver }
            return (gone, endings.isEmpty)
        }
        return withExtendedLifetime(gone) { isDone }
    }

    fileprivate func interrupt() {
        endings.removeAll()
        sound?.hush()
    }

    func service() {}

    fileprivate var isAudible: Bool { (playing && sound != nil) || !endings.isEmpty }

    fileprivate func finish(into block: inout LoomAudioBlock, _ count: Int, voice: inout LoomAudioBlock) -> Bool {
        var used = false
        for index in endings.indices where !endings[index].isOver {
            endings[index].finish(into: &block, count, voice: &voice)
            used = true
        }
        return used
    }

    fileprivate func mix(into block: inout LoomAudioBlock, _ count: Int, voice: inout LoomAudioBlock, gains: SIMD2<Float>,
                         bearing: LoomAudioBearing?) -> Bool {
        guard playing else { return false }
        return sound?.mix(into: &block, count, voice: &voice, gains: gains, bearing: bearing, level: level) ?? false
    }
}

struct LoomAudioPace {
    let step: Double
    let filter: LoomAudioFilter

    init(_ ratio: Double, rate: Float) {
        step = LoomAudioFilter.step(ratio, rate: Double(rate))
        filter = LoomAudioFilter.filter(for: step)
    }
}

struct LoomAudioSound {
    private(set) var reader: LoomAudioReader
    var pace: LoomAudioPace
    var head: LoomAudioBinaural?
    var rises = false
    private(set) var isFresh = true
    private var left = LoomAudioRamp(0)
    private var right = LoomAudioRamp(0)
    private var presence = LoomAudioRamp(0)
    private var headTurns = false
    private var framesLeft = LoomAudioMixer.rampFrames

    init(reader: LoomAudioReader, pace: LoomAudioPace, head: LoomAudioBinaural?) {
        (self.reader, self.pace, self.head) = (reader, pace, head)
    }

    var bytes: Int { reader.bufferBytes + (head == nil ? 0 : LoomAudioBinaural.bytes) }
    var isOver: Bool { framesLeft == 0 }

    mutating func end() {
        let frames = min(framesLeft, reader.framesLeft(pace.step))
        left.end(over: frames)
        right.end(over: frames)
        presence.end(over: frames)
    }

    mutating func hush() {
        guard !isFresh else { return }
        left.jump(to: 0)
        right.jump(to: 0)
        presence.jump(to: 0)
    }

    mutating func finish(into block: inout LoomAudioBlock, _ count: Int, voice: inout LoomAudioBlock) {
        let count = min(count, framesLeft)
        _ = play(into: &block, count, voice: &voice)
        framesLeft -= count
    }

    mutating func mix(into block: inout LoomAudioBlock, _ count: Int, voice: inout LoomAudioBlock, gains: SIMD2<Float>,
                      bearing: LoomAudioBearing?, level: Float) -> Bool {
        if bearing != nil || headTurns { turnHead(bearing, level) }
        let target = bearing != nil ? .zero : gains * level
        if isFresh {
            left.jump(to: rises ? 0 : target.x)
            right.jump(to: rises ? 0 : target.y)
            isFresh = false
        }
        left.move(to: target.x)
        right.move(to: target.y)
        defer { if headTurns { headTurns = bearing != nil || !presence.isSilent } }
        return play(into: &block, count, voice: &voice)
    }

    private mutating func play(into block: inout LoomAudioBlock, _ count: Int, voice: inout LoomAudioBlock) -> Bool {
        let read = reader.read(count, pace, into: &voice)
        guard headTurns else {
            block.add(voice, read, left: &left, right: &right)
            return read > 0
        }
        if !(left.isSilent && right.isSilent) { block.add(voice, read, left: &left, right: &right) }
        guard read > 0 || head?.isRinging == true else { return false }
        head?.mix(voice.left, read, count, gain: &presence, into: &block)
        return true
    }

    private mutating func turnHead(_ bearing: LoomAudioBearing?, _ level: Float) {
        if let bearing, isFresh || !headTurns {
            head?.reset(to: bearing, midway: !isFresh || rises)
            presence.jump(to: 0)
            headTurns = true
        } else if let bearing {
            head?.glide(to: bearing)
        }
        let target = (bearing?.gain ?? 0) * level
        if isFresh { presence.jump(to: rises ? 0 : target) }
        presence.move(to: target)
    }
}

struct LoomAudioRest {
    let clip: LoomAudioClip
    var head: LoomAudioReadHead
    var fraction: Int
}

struct LoomAudioReader {
    static let chunk = 2112

    let ratio: Double
    private let clip: LoomAudioClip
    private let mono: Bool
    private var fraction: Int
    private var head: LoomAudioReadHead
    private var scratch: [[Float]]
    private var past = [Float](repeating: 0, count: LoomAudioFilter.reach * 2)
    private var position = LoomAudioFilter.reach
    private var filled = LoomAudioFilter.reach
    private var filter: LoomAudioFilter?
    private var former: LoomAudioFilter?
    private var changing = 0
    private var end = Int.max

    init(_ rest: LoomAudioRest, mono: Bool) {
        (clip, head, fraction) = (rest.clip, rest.head, rest.fraction)
        self.mono = mono && clip.channels > 1
        ratio = Double(clip.sourceRate) / LoomAudioEngine.sampleRate
        scratch = [[Float]](repeating: [Float](repeating: 0, count: Self.chunk), count: clip.channels)
        let before = min(LoomAudioFilter.reach, head.cursor)
        for channel in scratch.indices {
            clip.read(channel: channel, from: head.cursor - before, count: before, into: &scratch[channel], at: LoomAudioFilter.reach - before)
        }
        fill()
    }

    var bufferBytes: Int { (scratch.count * Self.chunk + past.count) * 4 }

    var rest: LoomAudioRest {
        var place = head
        place.back(end == .max ? filled - position : end - position)
        return LoomAudioRest(clip: clip, head: place, fraction: fraction)
    }

    func framesLeft(_ step: Double) -> Int {
        guard !head.loops, step > 0 else { return .max }
        let left = head.frames - rest.head.cursor
        guard left > 0 else { return .max }
        return max(1, Int(min(1e9, ((Double(left) - Double(fraction) / Double(LoomAudioFilter.whole)) / step).rounded(.up))))
    }

    mutating func read(_ count: Int, _ pace: LoomAudioPace, into voice: inout LoomAudioBlock) -> Int {
        var done = 0
        if filter == nil { filter = pace.filter }
        while done < count {
            let isStraight = pace.step == 1 && fraction == 0 && changing == 0 && filter?.number == 0
            settle(isStraight ? 2 : LoomAudioFilter.reach)
            guard position < end else { break }
            if isStraight {
                let run = min(count - done, min(filled, end) - position)
                copy(run, into: &voice, at: done)
                position += run
                done += run
            } else {
                done += resample(count - done, pace, into: &voice, at: done)
            }
        }
        return done
    }

    private func copy(_ count: Int, into voice: inout LoomAudioBlock, at start: Int) {
        let source = position..<(position + count), target = start..<(start + count)
        voice.left.replaceSubrange(target, with: scratch[0][source])
        voice.right.replaceSubrange(target, with: scratch[scratch.count - 1][source])
        if mono { mix(target, of: &voice) }
    }

    private func mix(_ target: Range<Int>, of voice: inout LoomAudioBlock) {
        for index in target { voice.left[index] = (voice.left[index] + voice.right[index]) * 0.5 }
        voice.right.replaceSubrange(target, with: voice.left[target])
    }

    private mutating func resample(_ count: Int, _ pace: LoomAudioPace, into voice: inout LoomAudioBlock, at start: Int) -> Int {
        change(to: pace.filter)
        guard let filter else { return count }
        let run = changing > 0 ? min(count, changing) : count
        let step = Int(pace.step * Double(LoomAudioFilter.whole)), last = min(filled - LoomAudioFilter.reach, end)
        let (first, second, isStereo) = (scratch[0], scratch[scratch.count - 1], scratch.count > 1)
        var done = 0
        if changing == 0 {
            let room = (last - position) << LoomAudioFilter.fractionBits - fraction - 1
            done = min(run, step > 0 ? room / step + 1 : run) & ~3
            filter.fours(first, second, isStereo: isStereo, from: position, fraction, pace: step, frames: done, &voice.left, &voice.right, at: start)
            advance(done * step, last)
        }
        while done < run, position < last {
            var value = filter.value(first, second, isStereo: isStereo, at: position, fraction)
            if changing > 0, let former {
                let share = Float(changing - done) / Float(LoomAudioMixer.rampFrames)
                value += (former.value(first, second, isStereo: isStereo, at: position, fraction) - value) * share
            }
            (voice.left[start + done], voice.right[start + done]) = (value.x, value.y)
            advance(step, last)
            done += 1
        }
        changing -= min(changing, done)
        if mono { mix(start..<(start + done), of: &voice) }
        return done
    }

    private mutating func change(to next: LoomAudioFilter) {
        guard let filter, filter.number != next.number else { return }
        if next.number > filter.number {
            self.filter = next
            if let former, former.number < next.number { changing = 0 }
        } else if changing == 0 {
            (former, self.filter, changing) = (filter, next, LoomAudioMixer.rampFrames)
        }
    }

    private mutating func advance(_ distance: Int, _ last: Int) {
        fraction += distance
        let whole = min(fraction >> LoomAudioFilter.fractionBits, last - position)
        position += whole
        fraction -= whole << LoomAudioFilter.fractionBits
    }

    private mutating func settle(_ ahead: Int) {
        while position < end {
            if position + ahead >= filled {
                refill()
            } else if fraction >= LoomAudioFilter.whole {
                fraction -= LoomAudioFilter.whole
                position += 1
            } else {
                return
            }
        }
    }

    private mutating func refill() {
        let dropped = position - LoomAudioFilter.reach
        for channel in scratch.indices {
            let kept = 0..<(filled - dropped)
            past.replaceSubrange(kept, with: scratch[channel][dropped..<filled])
            scratch[channel].replaceSubrange(kept, with: past[kept])
        }
        position = LoomAudioFilter.reach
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
