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

    public init(_ letters: [Letter], isRightToLeft: Bool) {
        guard let first = letters.first, let last = letters.last else { return }
        let order = letters.indices.sorted { a, b in
            let (one, other) = (letters[a], letters[b])
            if one.leading != other.leading { return one.leading < other.leading }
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
        places = found
    }

    public func place(of index: Int) -> Place? { places.first { $0.index == index } }

    public func place(besides x: CGFloat, right: Bool) -> Place? {
        right ? places.first { $0.x > x + 0.5 } ?? places.last : places.last { $0.x < x - 0.5 } ?? places.first
    }
}
