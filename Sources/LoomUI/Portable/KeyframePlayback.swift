import Foundation
import LoomCore

struct LoomKeyframePlayback: Equatable {
    enum Begin: Equatable {
        case atOnce
        case held(at: Double)
        case hostTime(Double, delay: Double, fillsBefore: Bool)
        case afterCommit(delay: Double)
    }

    let duration: Double
    let repeatCount: Float
    let autoreverses: Bool
    let timeOffset: Double
    let begin: Begin

    var staysInstalled: Bool {
        if case .held = begin { return true }
        return repeatCount == .infinity
    }

    init(_ frames: LoomKeyframes, maximumDuration: Double, maximumRepeats: Float, scrubbed: Bool, now: @autoclosure () -> Double) {
        let frames = LoomMotionLimits(duration: maximumDuration, repeats: maximumRepeats).limited(frames)
        duration = frames.duration
        guard !scrubbed else {
            (repeatCount, autoreverses, timeOffset, begin) = (0, false, 0, .held(at: 1e-6))
            return
        }
        repeatCount = frames.repeatCount
        autoreverses = frames.autoreverse
        let delay = frames.delay
        if frames.since == nil, frames.globalPhase {
            let start = now() + delay, period = duration * (frames.autoreverse ? 2 : 1)
            timeOffset = (period > 0 ? fmod(start, period) : 0) + frames.offset
            begin = .hostTime(start, delay: 0, fillsBefore: false)
            return
        }
        timeOffset = frames.offset > 0 ? frames.offset : 0
        begin = frames.since.map { .hostTime($0, delay: delay, fillsBefore: true) } ?? (delay > 0 ? .afterCommit(delay: delay) : .atOnce)
    }

    func clock(of frames: LoomKeyframes, from now: Double) -> LoomKeyframeClock {
        var played = frames
        (played.duration, played.repeatCount, played.autoreverse, played.offset) = (duration, repeatCount, autoreverses, timeOffset)
        switch begin {
        case .atOnce, .held: return LoomKeyframeClock(played, start: now)
        case let .hostTime(time, delay, _): return LoomKeyframeClock(played, start: time + delay)
        case let .afterCommit(delay): return LoomKeyframeClock(played, start: now + delay)
        }
    }
}
