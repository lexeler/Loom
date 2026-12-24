struct SpellingWordList {
    fileprivate var letters: [UInt16] = []
    fileprivate var ends: [UInt32] = [0]
    fileprivate var sets: [UInt32] = []

    init(_ largest: Int) { letters.reserveCapacity(largest) }

    mutating func append(_ word: [UInt16], _ flags: UInt32) {
        letters.append(contentsOf: word)
        ends.append(UInt32(letters.count))
        sets.append(flags)
    }
}

final class SpellingWords: Sendable {
    private static let homonyms = 64

    private let letters: [UInt16]
    private let ends: [UInt32]
    private let sets: [UInt32]
    private let table: [UInt32]
    private let marks: [UInt8]

    init(_ list: SpellingWordList) {
        let letters = Self.trimmed(list.letters), ends = Self.trimmed(list.ends), count = list.sets.count
        var size = 16
        while size < count * 3 / 2 { size *= 2 }
        var table = Array(repeating: UInt32(0), count: size), marks = Array(repeating: UInt8(0), count: size)
        for word in 0 ..< count {
            let range = Int(ends[word]) ..< Int(ends[word + 1])
            let hash = SpellingHash(letters, range), mark = hash.mark
            var slot = hash.slot & (size - 1), same = 0
            while marks[slot] != 0 {
                let other = Int(table[slot])
                if marks[slot] == mark, letters[Int(ends[other]) ..< Int(ends[other + 1])] == letters[range] { same += 1 }
                if same >= Self.homonyms { break }
                slot = (slot + 1) & (size - 1)
            }
            if same < Self.homonyms { (table[slot], marks[slot]) = (UInt32(word), mark) }
        }
        (self.letters, self.ends, sets, self.table, self.marks) = (letters, ends, Self.trimmed(list.sets), table, marks)
    }

    private static func trimmed<Element>(_ array: [Element]) -> [Element] {
        var result: [Element] = []
        result.reserveCapacity(array.count)
        result.append(contentsOf: array)
        return result
    }

    var count: Int { sets.count }

    subscript(word: Int) -> ArraySlice<UInt16> { letters[Int(ends[word]) ..< Int(ends[word + 1])] }

    func flags(_ word: Int) -> UInt32 { sets[word] }

    private func length(_ word: Int) -> Int { Int(ends[word + 1] - ends[word]) }

    private func matches(_ word: Int, _ head: [UInt16], _ range: Range<Int>, _ tail: [UInt16], _ strip: Range<Int>) -> Bool {
        guard length(word) == range.count + strip.count else { return false }
        let start = Int(ends[word]) - range.lowerBound, middle = start + range.upperBound - strip.lowerBound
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
