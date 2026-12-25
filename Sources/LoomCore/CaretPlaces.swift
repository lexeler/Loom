import Foundation

public struct LoomCaretPlaces {
    public struct Letter {
        public let range: Range<Int>
        public let leading: CGFloat
        public let trailing: CGFloat
        public let isRightToLeft: Bool

        public init(range: Range<Int>, leading: CGFloat, trailing: CGFloat, isRightToLeft: Bool) {
            self.range = range
            self.leading = leading
            self.trailing = trailing
            self.isRightToLeft = isRightToLeft
        }
    }

    public struct Place: Equatable {
        public let index: Int
        public let x: CGFloat
    }

    public private(set) var places: [Place] = []
    public private(set) var stops: [Place] = []
    private var unseen: [Int: Int] = [:]

    public init(_ all: [Letter], isRightToLeft: Bool, isContinued: Bool = false) {
        guard let first = all.first, let last = all.last else { return }
        func isSeen(_ letter: Letter) -> Bool { abs(letter.trailing - letter.leading) > 0.01 }
        let seen = all.filter(isSeen), kept = seen.isEmpty ? [first] : seen
        let letters = kept.indices.map { index in
            let from = index == 0 ? first.range.lowerBound : kept[index].range.lowerBound
            let to = index + 1 < kept.count ? kept[index + 1].range.lowerBound : last.range.upperBound
            return Letter(range: from..<to, leading: kept[index].leading, trailing: kept[index].trailing, isRightToLeft: kept[index].isRightToLeft)
        }
        let bounds = Set(letters.map(\.range.upperBound))
        var reached = first.range.lowerBound, next = 0
        for letter in all {
            if isSeen(letter) {
                reached = letters[next].range.upperBound
                next += 1
            }
            if !bounds.contains(letter.range.upperBound) { unseen[letter.range.upperBound] = reached }
        }
        let order = letters.indices.sorted { a, b in
            let (one, other) = (letters[a], letters[b])
            if abs(one.leading - other.leading) > 0.01 { return one.leading < other.leading }
            if one.isRightToLeft != other.isRightToLeft { return one.isRightToLeft }
            return one.isRightToLeft ? a > b : a < b
        }
        var ranks = [Int](repeating: 0, count: letters.count)
        for (rank, index) in order.enumerated() { ranks[index] = rank }
        func left(_ letter: Letter) -> CGFloat { letter.isRightToLeft ? letter.trailing : letter.leading }
        func right(_ letter: Letter) -> CGFloat { letter.isRightToLeft ? letter.leading : letter.trailing }
        let start = Place(index: first.range.lowerBound, x: isRightToLeft ? right(letters[order[order.count - 1]]) : left(letters[order[0]]))
        let end = Place(index: last.range.upperBound, x: isRightToLeft ? left(letters[order[0]]) : right(letters[order[order.count - 1]]))
        var found = order.map { Place(index: letters[$0].isRightToLeft ? letters[$0].range.upperBound : letters[$0].range.lowerBound, x: left(letters[$0])) }
        found.append(end)
        found[isRightToLeft ? 0 : letters.count] = end
        found[isRightToLeft ? letters.count : 0] = start
        var parts = [(letters: letters.indices, isRightToLeft: isRightToLeft, isTurned: false)]
        while let part = parts.popLast() {
            let ordered = part.letters.map { ranks[$0] }, low = ordered.min() ?? 0
            func rank(_ letter: Int) -> Int { part.isRightToLeft ? low + part.letters.upperBound - 1 - letter : low + letter - part.letters.lowerBound }
            var reached = -1
            let settled = part.letters.map { letter in
                let passed = part.isRightToLeft ? letters.count - 1 - ranks[letter] : ranks[letter]
                defer { reached = max(reached, passed) }
                return letters[letter].isRightToLeft == part.isRightToLeft && ranks[letter] == rank(letter) && passed > reached
            }
            for letter in part.letters.dropFirst() {
                let isBefore = settled[letter - 1 - part.letters.lowerBound], isAfter = settled[letter - part.letters.lowerBound]
                guard isBefore || isAfter else { continue }
                let x = isAfter ? letters[letter].leading : letters[letter - 1].trailing
                found[rank(letter) + (part.isRightToLeft ? 1 : 0)] = Place(index: letters[letter].range.lowerBound, x: x)
            }
            var from = part.letters.lowerBound
            while from < part.letters.upperBound {
                let isSettled = settled[from - part.letters.lowerBound]
                let to = (from..<part.letters.upperBound).first { settled[$0 - part.letters.lowerBound] != isSettled } ?? part.letters.upperBound
                let isWhole = to - from == part.letters.count
                if !isSettled, to - from > 1, !(isWhole && part.isTurned) { parts.append((from..<to, !part.isRightToLeft, isWhole)) }
                from = to
            }
        }
        var held: Set<Int> = [found[0].index, found[letters.count].index]
        let repeated = (1..<letters.count).filter { !held.insert(found[$0].index).inserted }
        var free = Set(letters.map(\.range.upperBound) + [first.range.lowerBound]).subtracting(held)
        for gap in repeated {
            let before = letters[order[gap - 1]], after = letters[order[gap]]
            let beside = [before.isRightToLeft ? before.range.lowerBound : before.range.upperBound, after.isRightToLeft ? after.range.upperBound : after.range.lowerBound]
            guard let index = beside.first(where: free.contains) ?? free.min() else { break }
            free.remove(index)
            found[gap] = Place(index: index, x: found[gap].x)
        }
        places = found
        stops = isContinued ? found.filter { $0.index != last.range.upperBound } : found
    }

    public func place(of index: Int) -> Place? {
        let shown = unseen[index] ?? index
        return places.first { $0.index == shown }
    }

    public func stop(besides index: Int?, x: CGFloat, right: Bool) -> Place? {
        guard let shown = index.map({ unseen[$0] ?? $0 }), let at = stops.firstIndex(where: { $0.index == shown }) else {
            return right ? stops.first { $0.x > x + 0.5 } : stops.last { $0.x < x - 0.5 }
        }
        let next = right ? at + 1 : at - 1
        return stops.indices.contains(next) ? stops[next] : nil
    }
}
