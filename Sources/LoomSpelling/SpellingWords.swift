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

    let letters: [UInt16]
    let ends: [UInt32]
    let endMask: UInt32
    let simBuckets: [Int]
    let simLetters: [UInt64]
    let simBigrams: [UInt64]
    let simWords: [UInt32]
    private let sets: [UInt32]
    private let flagShift: UInt32
    private let table: [UInt32]
    private let marks: [UInt8]

    static func bigramBit(_ first: UInt16, _ second: UInt16) -> UInt64 {
        1 &<< UInt64((first &* 29 &+ second) & 63)
    }

    init(_ list: SpellingWordList, letters casing: SpellingLetters = .usual, flags: SpellingFlagTable? = nil) {
        let letters = Self.trimmed(list.letters), entries = list.entries
        let count = entries.count - 1
        func isHidden(_ word: Int) -> Bool { flags?.contains(entries[word + 1].flags, SpellingFlagSets.hidden) ?? false }
        var size = 16
        while size < count * 3 / 2 { size *= 2 }
        var table = Array(repeating: UInt32(0), count: size), marks = Array(repeating: UInt8(0), count: size)
        var rawLetters = Array(repeating: UInt64(0), count: count)
        var rawBigrams = Array(repeating: UInt64(0), count: count)
        var maxLen = 0
        for word in 0 ..< count { maxLen = max(maxLen, Int(entries[word + 1].end - entries[word].end)) }
        var bucketCounts = Array(repeating: 0, count: maxLen + 1)
        for word in 0 ..< count {
            let start = Int(entries[word].end), end = Int(entries[word + 1].end)
            var hash = SpellingHash(), lmask: UInt64 = 0, bmask: UInt64 = 0, prev: UInt16 = 0
            for at in start ..< end {
                let raw = letters[at]
                hash.add(raw)
                let low = casing.lower(raw)
                lmask |= 1 &<< UInt64(low & 63)
                if at > start { bmask |= Self.bigramBit(prev, low) }
                prev = low
            }
            rawLetters[word] = lmask
            rawBigrams[word] = bmask
            if !isHidden(word) { bucketCounts[end - start] += 1 }
            let mark = hash.mark
            var slot = hash.slot & (size - 1), same = 0
            while marks[slot] != 0 {
                let other = Int(table[slot])
                if marks[slot] == mark, letters[Int(entries[other].end) ..< Int(entries[other + 1].end)] == letters[start ..< end] { same += 1 }
                if same >= Self.homonyms { break }
                slot = (slot + 1) & (size - 1)
            }
            if same < Self.homonyms { (table[slot], marks[slot]) = (UInt32(word), mark) }
        }
        var simBuckets = Array(repeating: 0, count: maxLen + 2)
        for len in 0 ... maxLen { simBuckets[len + 1] = simBuckets[len] + bucketCounts[len] }
        let simCount = simBuckets[maxLen + 1]
        var cursor = simBuckets
        var simLetters = Array(repeating: UInt64(0), count: simCount)
        var simBigrams = Array(repeating: UInt64(0), count: simCount)
        var simWords = Array(repeating: UInt32(0), count: simCount)
        for word in 0 ..< count where !isHidden(word) {
            let length = Int(entries[word + 1].end - entries[word].end), pos = cursor[length]
            cursor[length] = pos + 1
            simLetters[pos] = rawLetters[word]
            simBigrams[pos] = rawBigrams[word]
            simWords[pos] = UInt32(word)
        }
        (self.letters, self.table, self.marks) = (letters, table, marks)
        (self.simBuckets, self.simLetters, self.simBigrams, self.simWords) = (simBuckets, simLetters, simBigrams, simWords)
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

    func offset(_ index: Int) -> Int { Int(ends[index] & endMask) }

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
