struct SpellingWordList {
    fileprivate var letters: [UInt16] = []
    fileprivate var entries: [(end: UInt32, flags: UInt32)] = [(0, 0)]
    fileprivate var largestSet: UInt32 = 0

    init(_ largest: Int) { letters.reserveCapacity(largest) }

    @inline(__always) mutating func append(_ word: [UInt16], _ flags: UInt32) {
        letters.append(contentsOf: word)
        entries.append((UInt32(letters.count), flags))
        largestSet = max(largestSet, flags)
    }
}

final class SpellingWords: Sendable {
    private static let homonyms = 64

    private let letters: [UInt16]
    private let ends: [UInt32]
    private let sets: [UInt32]
    private let endMask: UInt32
    private let flagShift: UInt32
    private let table: [UInt32]
    private let marks: [UInt8]

    init(_ list: SpellingWordList) {
        let letters = Self.trimmed(list.letters), entries = list.entries
        let count = entries.count - 1
        var size = 16
        while size < count * 3 / 2 { size *= 2 }
        var table = Array(repeating: UInt32(0), count: size), marks = Array(repeating: UInt8(0), count: size)
        for word in 0 ..< count {
            let range = Int(entries[word].end) ..< Int(entries[word + 1].end)
            let hash = SpellingHash(letters, range), mark = hash.mark
            var slot = hash.slot & (size - 1), same = 0
            while marks[slot] != 0 {
                let other = Int(table[slot])
                if marks[slot] == mark, letters[Int(entries[other].end) ..< Int(entries[other + 1].end)] == letters[range] { same += 1 }
                if same >= Self.homonyms { break }
                slot = (slot + 1) & (size - 1)
            }
            if same < Self.homonyms { (table[slot], marks[slot]) = (UInt32(word), mark) }
        }
        (self.letters, self.table, self.marks) = (letters, table, marks)
        let spare = UInt32(letters.count).leadingZeroBitCount, bits = UInt32.bitWidth - spare
        if bits < UInt32.bitWidth, list.largestSet <= UInt32.max >> bits {
            endMask = UInt32.max >> spare
            flagShift = UInt32(bits)
            let packed = entries.map { $0.end | ($0.flags &<< bits) }
            (ends, sets) = (packed, packed)
        } else {
            endMask = .max
            flagShift = 0
            ends = entries.map { $0.end }
            sets = entries.map { $0.flags }
        }
    }

    private static func trimmed(_ array: [UInt16]) -> [UInt16] {
        var result: [UInt16] = []
        result.reserveCapacity(array.count)
        result.append(contentsOf: array)
        return result
    }

    var count: Int { ends.count - 1 }

    private func offset(_ index: Int) -> Int { Int(ends[index] & endMask) }

    subscript(word: Int) -> ArraySlice<UInt16> { letters[offset(word) ..< offset(word + 1)] }

    func flags(_ word: Int) -> UInt32 { sets[word + 1] &>> flagShift }

    private func length(_ word: Int) -> Int { offset(word + 1) - offset(word) }

    private func matches(_ word: Int, _ head: [UInt16], _ range: Range<Int>, _ tail: [UInt16], _ strip: Range<Int>) -> Bool {
        guard length(word) == range.count + strip.count else { return false }
        let start = offset(word) - range.lowerBound, middle = start + range.upperBound - strip.lowerBound
        for at in range where letters[start + at] != head[at] { return false }
        for at in strip where letters[middle + at] != tail[at] { return false }
        return true
    }

    func next(_ hash: SpellingHash, _ steps: inout Int, _ head: [UInt16], _ range: Range<Int>, _ tail: [UInt16], _ strip: Range<Int>) -> Int? {
        let mark = hash.mark
        var slot = (hash.slot + steps) & (marks.count - 1)
        while marks[slot] != 0 {
            steps += 1
            if marks[slot] == mark, matches(Int(table[slot]), head, range, tail, strip) { return Int(table[slot]) }
            slot = (slot + 1) & (marks.count - 1)
        }
        return nil
    }

    func contains(_ word: [UInt16]) -> Bool {
        var steps = 0
        return next(SpellingHash(word, word.indices), &steps, word, word.indices, [], 0 ..< 0) != nil
    }
}
