import Foundation

public enum LoomKeyframeMoment {
    case own(Double)
    case retimed(LoomKeyframeWarp)

    public init?(timeline: (LoomKeyframeTimeline, Double)?, duration: Double, at now: Double, own: () -> Double?) {
        if let (timeline, since) = timeline {
            guard let warp = LoomKeyframeWarp(timeline, since: since, duration: duration, at: now) else { return nil }
            self = .retimed(warp)
        } else {
            guard let progress = own() else { return nil }
            self = .own(progress)
        }
    }

    public var progress: Double {
        if case let .retimed(warp) = self { return warp.progress }
        if case let .own(progress) = self { return progress }
        return 0
    }

    public func value(of track: LoomKeyframeTrack) -> Double? {
        let value: Double
        if case let .retimed(warp) = self { value = track.value(at: warp) } else if case let .own(progress) = self { value = track.value(at: progress) } else { return nil }
        return value.isFinite ? value : nil
    }
}

public struct LoomKeyframeRetiming {
    private weak var owner: Element?
    private var isOver = false

    public init(by owner: Element) { self.owner = owner }

    private var timeline: LoomKeyframeTimeline? { owner?.style.keyframes?.timeline }
    public var isRunning: Bool { !isOver && timeline != nil }

    public mutating func moment(at time: Double, duration: Double, ends: Bool, own: Double?) -> LoomKeyframeMoment? {
        if isOver { return nil }
        guard let timeline else { return own.map { .own($0) } }
        let moment = LoomKeyframeMoment(timeline: (timeline, timeline.since), duration: duration, at: time) { nil }
        if moment == nil, ends { isOver = true }
        return moment
    }
}

public struct LoomShownLetters {
    public var text: String
    public var copies: [(offset: Double, opacity: Double)] = []
    public var opacity = 1.0
    public var copyColor: ColorRef?
}

public struct LoomLetterTrack {
    public let isSampled: Bool
    private let texts: [String]
    private let keys: [Double]
    private let copies: [(offset: LoomKeyframeTrack, fade: LoomKeyframeTrack)]
    private let copyColor: ColorRef?

    public init?(_ k: LoomKeyframes, for element: Element, isSampled: Bool, y: LoomKeyframeTrack?) {
        guard element.kind == .text, let values = k.lists["text"] else { return nil }
        let s = element.style
        self.isSampled = isSampled && s.rawText.isEmpty && s.markdown.isEmpty && s.spans.isNull && s.secretText.isEmpty
        texts = values.map { $0.asString ?? "" }
        keys = k.stepKeys(values.count)
        copies = self.isSampled ? y.flatMap { k.copies?.tracks(alongside: $0) } ?? [] : []
        copyColor = k.copies.flatMap { ColorRef($0.color) }
    }

    public func shown(at moment: LoomKeyframeMoment, opacity: Double) -> LoomShownLetters {
        var shown = LoomShownLetters(text: texts[LoomKeyframes.step(at: moment.progress, of: texts.count, in: keys)])
        guard !copies.isEmpty else { return shown }
        shown.opacity = opacity
        shown.copyColor = copyColor
        shown.copies = copies.map { (moment.value(of: $0.offset) ?? 0, min(1, max(0, moment.value(of: $0.fade) ?? 0))) }
        return shown
    }
}

extension LoomKeyframes {
    public var followsTimeline: Bool { repeatCount == 0 && !autoreverse }

    public func canBeSampled(scrubbed: Bool) -> Bool {
        (since != nil || delay == 0) && !globalPhase && !scrubbed && settle == 0 && lists["matrix"] == nil
    }

    public func stepKeys(_ count: Int) -> [Double] {
        if let times, times.count == count { return times + [1] }
        return (0 ... count).map { Double($0) / Double(max(1, count)) }
    }

    public static func step(at progress: Double, of count: Int, in keys: [Double]) -> Int {
        var index = 0
        while index < count - 1, progress >= keys[index + 1] { index += 1 }
        return index
    }
}

extension Element {
    public var timelineAncestor: Element? {
        parent?.nearest { $0.style.keyframes?.timeline != nil }
    }
}

extension LoomKeyframeCopies {
    public func tracks(alongside y: LoomKeyframeTrack) -> [(offset: LoomKeyframeTrack, fade: LoomKeyframeTrack)]? {
        guard count > 0, y.values.count == spacing.count, spacing.count == counts.count, counts.count == alpha.count else { return nil }
        return (1 ..< count).map { index in
            let offset = spacing.indices.map { key -> Double in
                let count = counts[key].rounded()
                return count > 1 ? -spacing[key] * min(1, Double(index) / (count - 1)) : 0
            }
            let fade = alpha.indices.map { key -> Double in
                let count = counts[key].rounded()
                guard count > Double(index), let row = Int(exactly: count), weights.indices.contains(row), weights[row].indices.contains(index) else { return 0 }
                return alpha[key] * weights[row][index]
            }
            return (LoomKeyframeTrack(offset, alongside: y), LoomKeyframeTrack(fade, alongside: y))
        }
    }
}
