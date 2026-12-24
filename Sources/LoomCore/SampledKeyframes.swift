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
        var candidate = parent
        while let element = candidate {
            if element.style.keyframes?.timeline != nil { return element }
            candidate = element.parent
        }
        return nil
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
