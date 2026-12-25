import Foundation

enum LoomAtlasGeometry {
    static func frame(index: Int, columns: Int, width: Int, height: Int, margin: Int, spacing: Int)
        -> (x: Int, y: Int, width: Int, height: Int)? {
        guard index >= 0, columns > 0, width > 0, height > 0, margin >= 0, spacing >= 0 else { return nil }
        func offset(_ index: Int, _ size: Int) -> Int? {
            let (stride, strideOverflow) = size.addingReportingOverflow(spacing)
            let (offset, offsetOverflow) = index.multipliedReportingOverflow(by: stride)
            let (start, startOverflow) = margin.addingReportingOverflow(offset)
            guard !strideOverflow, !offsetOverflow, !startOverflow, start <= Int.max - size else { return nil }
            return start
        }
        guard let x = offset(index % columns, width), let y = offset(index / columns, height) else { return nil }
        return (x, y, width, height)
    }
}

public struct LoomSpriteEvent: Equatable {
    public var frame: Int32
    public var name: String
    public init(frame: Int32, name: String) {
        self.frame = frame
        self.name = name
    }
}

public struct LoomSpriteClip: Equatable {
    public static let minHold: Double = 0.001
    public static let maxHold: Double = 3600

    public var name: String
    public var frames: [Int32]
    public var fps: Float
    public var holds: [Double]
    public var loop: Bool
    public var next: String?
    public var events: [LoomSpriteEvent]

    public init(name: String, frames: [Int32], fps: Float = 10, holds: [Double] = [], loop: Bool = true, next: String? = nil, events: [LoomSpriteEvent] = []) {
        self.name = name
        self.frames = frames.isEmpty ? [0] : frames
        self.fps = fps.isFinite ? max(0, min(240, fps)) : 10
        self.holds = holds.count == self.frames.count && holds.allSatisfy { $0.isFinite && $0 > 0 }
            ? holds.map { min(max($0, Self.minHold), Self.maxHold) } : []
        self.loop = loop
        self.next = next
        self.events = events
    }

    public var isAnimated: Bool { !holds.isEmpty || fps > 0 }

    public func hold(at index: Int) -> Double {
        if holds.indices.contains(index) { return holds[index] }
        return fps > 0 ? 1 / Double(fps) : 0
    }
}

public struct LoomSpriteSheet: Equatable {
    public static let maxClips = 64
    public static let maxFramesPerClip = 256
    public static let maxEventsPerClip = 32

    public var image: String
    public var frameWidth: Int
    public var frameHeight: Int
    public var columns: Int
    public var margin: Int
    public var spacing: Int
    public var clips: [LoomSpriteClip]

    public init(image: String, frameWidth: Int, frameHeight: Int, columns: Int, margin: Int = 0, spacing: Int = 0, clips: [LoomSpriteClip] = []) {
        self.image = image
        self.frameWidth = max(1, frameWidth)
        self.frameHeight = max(1, frameHeight)
        self.columns = max(1, columns)
        self.margin = max(0, margin)
        self.spacing = max(0, spacing)
        self.clips = Array(clips.prefix(Self.maxClips))
    }

    public func clipIndex(_ name: String) -> Int? {
        clips.firstIndex { $0.name == name }
    }

    public func sourceRect(frame: Int32) -> (x: Int, y: Int, width: Int, height: Int) {
        LoomAtlasGeometry.frame(index: max(0, Int(frame)), columns: columns, width: frameWidth, height: frameHeight,
                                margin: margin, spacing: spacing) ?? (0, 0, 0, 0)
    }
}

public struct LoomSpriteAnimator: Equatable {
    public private(set) var clip: Int = 0
    public private(set) var index: Int = 0
    public private(set) var time: Double = 0
    public private(set) var finished = false
    public var speed: Float = 1

    private struct FrameClock {
        static let maxFramesPerOrigin = 65_536
        var seconds = 0.0
        var error = 0.0
        var frames = 0
        var rate: Float = 0
        var holds: [Double] = []
        var boundary = 0.0

        mutating func add(_ dt: Double) {
            let increment = dt - error
            let sum = seconds + increment
            error = (sum - seconds) - increment
            seconds = sum
        }

        static func start(_ clip: LoomSpriteClip, index: Int, time: Double) -> FrameClock {
            var clock = FrameClock(seconds: time)
            clock.rate = clip.fps
            clock.holds = clip.holds
            clock.boundary = clip.holds.isEmpty ? 0 : clip.hold(at: index)
            return clock
        }

        func matches(_ clip: LoomSpriteClip) -> Bool {
            rate == clip.fps && holds == clip.holds
        }
    }
    private var clock = FrameClock()

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.clip == rhs.clip && lhs.index == rhs.index && lhs.time == rhs.time
            && lhs.finished == rhs.finished && lhs.speed == rhs.speed
    }

    public init(clip: Int = 0) {
        self.clip = clip
    }

    public func frame(in sheet: LoomSpriteSheet) -> Int32 {
        guard clip >= 0, clip < sheet.clips.count else { return 0 }
        let frames = sheet.clips[clip].frames
        guard !frames.isEmpty else { return 0 }
        return frames[min(index, frames.count - 1)]
    }

    public mutating func play(_ clip: Int, restart: Bool = false) {
        guard restart || clip != self.clip else { return }
        self.clip = clip
        index = 0
        time = 0
        finished = false
        clock = FrameClock()
    }

    public mutating func seek(_ seconds: Double, sheet: LoomSpriteSheet) {
        guard clip >= 0, clip < sheet.clips.count, seconds.isFinite else { return }
        let c = sheet.clips[clip]
        guard c.isAnimated, !c.frames.isEmpty else { return }
        let seconds = max(0, seconds)
        if !c.holds.isEmpty {
            seekHolds(seconds, clip: c)
            return
        }
        let rate = Double(c.fps)
        let nearest = (seconds * rate).rounded()
        let raw = seconds < nearest / rate ? nearest - 1 : nearest
        let last = c.frames.count - 1
        if c.loop {
            if let total = Int(exactly: raw) {
                index = total % c.frames.count
            } else {
                let cycle = Double(c.frames.count) / rate
                let progress = seconds.truncatingRemainder(dividingBy: cycle)
                index = Int(min(Double(last), (progress * rate).rounded(.down)))
            }
        } else {
            index = Int(min(Double(last), raw))
        }
        if Int(exactly: raw) != nil {
            time = min(1 / rate, max(0, seconds - raw / rate))
        } else {
            time = seconds.truncatingRemainder(dividingBy: 1 / rate)
        }
        clock = FrameClock()
        finished = !c.loop && raw >= Double(c.frames.count)
    }

    private mutating func seekHolds(_ seconds: Double, clip c: LoomSpriteClip) {
        let holds = c.holds
        let total = holds.reduce(0, +)
        let last = holds.count - 1
        let t = c.loop ? seconds.truncatingRemainder(dividingBy: total) : seconds
        if t.nextUp >= total {
            index = c.loop ? 0 : last
            time = 0
            finished = !c.loop
            clock = FrameClock()
            return
        }
        var start = 0.0
        var i = 0
        while i < last, t.nextUp >= start + holds[i] {
            start += holds[i]
            i += 1
        }
        index = i
        time = max(0, t - start)
        finished = false
        clock = FrameClock()
    }

    @discardableResult
    public mutating func advance(_ dt: Double, sheet: LoomSpriteSheet, event: (_ clip: Int, _ name: String) -> Void, ended: (_ clip: Int) -> Void) -> Bool {
        guard clip >= 0, clip < sheet.clips.count, dt > 0, dt.isFinite, !finished else { return false }
        let start = (clip, index)
        var budget = 2 * LoomSpriteSheet.maxFramesPerClip
        let elapsed = dt * Double(max(0, speed))
        guard elapsed > 0, elapsed.isFinite, (time + elapsed).isFinite else { return false }
        let first = sheet.clips[clip]
        guard first.isAnimated, !first.frames.isEmpty else {
            time += elapsed
            clock = FrameClock()
            return false
        }
        if !clock.matches(first) || clock.frames >= FrameClock.maxFramesPerOrigin {
            clock = FrameClock.start(first, index: index, time: time)
        }
        clock.add(elapsed)
        time = max(0, clock.seconds - frameStart(clock, first, index))
        while budget > 0 {
            budget -= 1
            let c = sheet.clips[clip]
            guard c.isAnimated, !c.frames.isEmpty else {
                clock = FrameClock()
                break
            }
            let end = deadline(clock, c)
            guard clock.seconds.nextUp >= end else { break }
            clock.frames += 1
            time = max(0, clock.seconds - end)
            let playing = clip
            if index + 1 < c.frames.count {
                index += 1
            } else if c.loop {
                index = 0
            } else {
                ended(clip)
                if let n = c.next, let next = sheet.clipIndex(n), next != clip {
                    clip = next
                    index = 0
                    clock = FrameClock.start(sheet.clips[next], index: 0, time: time)
                } else {
                    finished = true
                    time = 0
                    break
                }
            }
            if clip == playing, !c.holds.isEmpty { clock.boundary += c.hold(at: index) }
            fire(sheet, event)
        }
        if time == 0 { clock = FrameClock() }
        return start != (clip, index)
    }

    private func frameStart(_ clock: FrameClock, _ clip: LoomSpriteClip, _ index: Int) -> Double {
        clip.holds.isEmpty ? Double(clock.frames) / Double(clip.fps) : clock.boundary - clip.hold(at: index)
    }

    private func deadline(_ clock: FrameClock, _ clip: LoomSpriteClip) -> Double {
        clip.holds.isEmpty ? Double(clock.frames + 1) / Double(clip.fps) : clock.boundary
    }

    func fire(_ sheet: LoomSpriteSheet, _ event: (Int, String) -> Void) {
        let c = sheet.clips[clip]
        guard !c.events.isEmpty else { return }
        let i = Int32(index)
        for e in c.events where e.frame == i { event(clip, e.name) }
    }

    public mutating func start(_ sheet: LoomSpriteSheet, event: (_ clip: Int, _ name: String) -> Void) {
        guard clip >= 0, clip < sheet.clips.count, index == 0, time == 0 else { return }
        fire(sheet, event)
    }
}
