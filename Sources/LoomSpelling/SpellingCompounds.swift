extension SpellingReader {
    struct Part {
        let start: Int
        let end: Int
        let set: UInt32
        let edges: UInt32
        let isPlain: Bool
        let forcesCapital: Bool
    }

    static let mostParts = 32

    func joins(_ word: [UInt16], capital: Bool) -> Bool {
        guard dictionary.rules.joins, word.count >= 2 * dictionary.rules.compoundLeast, word.count <= LoomSpellingDictionary.longestWord else { return false }
        var known: [Int: [Part]] = [:]
        checked = [:]
        if dictionary.rules.compound != 0 || dictionary.rules.compoundFirst != 0 || dictionary.rules.compoundLast != 0, joined(word, from: 0, after: [], capital: capital, &known), !isReplaceable(word, 0 ..< word.count) { return true }
        return dictionary.rules.patterns.contains { spend() && follows(word, $0, from: 0, part: 0, states: Self.closure($0, 1)) }
    }

    private func parts(_ word: [UInt16], _ start: Int, _ end: Int, _ place: Place, _ known: inout [Int: [Part]]) -> [Part] {
        let key = (start * 256 + end) * 4 + (place == .first ? 0 : place == .middle ? 1 : 2)
        if let found = known[key] { return found }
        let wanted = place == .first ? dictionary.rules.compoundFirst : place == .middle ? dictionary.rules.compoundMiddle : dictionary.rules.compoundLast
        var search = PartSearch(dictionary: dictionary, place: place, wanted: wanted, start: start, end: end)
        each(word, start ..< end, &search)
        known[key] = search.parts
        return search.parts
    }

    private struct PartSearch: SpellingSearch {
        let dictionary: LoomSpellingDictionary
        let place: Place
        let wanted: UInt16
        let start: Int
        let end: Int
        var parts: [Part] = []

        mutating func take(_ reading: Reading) -> Bool {
            let set = dictionary.words.flags(reading.word), isPlain = reading.prefix < 0 && reading.suffix < 0
            guard !dictionary.has(set, dictionary.rules.forbidden), !dictionary.has(set, SpellingFlagSets.hidden),
                  dictionary.marks(reading, dictionary.rules.compound) || dictionary.marks(reading, wanted), dictionary.fits(reading, place) else { return false }
            if place != .last, dictionary.has(set, dictionary.rules.compoundForbid) { return false }
            let edges = reading.suffix >= 0 ? dictionary.rules.suffixes.affixes[reading.suffix].next : reading.prefix >= 0 ? dictionary.rules.prefixes.affixes[reading.prefix].next : 0
            parts.append(Part(start: start, end: end, set: set, edges: edges, isPlain: isPlain, forcesCapital: dictionary.marks(reading, dictionary.rules.forcesCapital)))
            return parts.count >= 8
        }
    }

    private func joined(_ word: [UInt16], from start: Int, after earlier: [Part], capital: Bool, _ known: inout [Int: [Part]]) -> Bool {
        guard spend(), earlier.count < Self.mostParts else { return false }
        if let last = earlier.last, word.count - start >= dictionary.rules.compoundLeast {
            for part in parts(word, start, word.count, .last, &known) where meets(word, last, part) && (capital || !part.forcesCapital) {
                if allows(word, earlier + [part]) { return true }
            }
        }
        var end = start + dictionary.rules.compoundLeast
        while end + dictionary.rules.compoundLeast <= word.count + (dictionary.rules.simplifiesTriple ? 1 : 0), end <= word.count {
            for part in parts(word, start, end, earlier.isEmpty ? .first : .middle, &known) where earlier.last.map({ meets(word, $0, part) }) ?? true {
                if end < word.count, joined(word, from: end, after: earlier + [part], capital: capital, &known) { return true }
                if dictionary.rules.simplifiesTriple, end - start > 1, word[end - 1] == word[end - 2], end - 1 > start, joined(word, from: end - 1, after: earlier + [part], capital: capital, &known) { return true }
                if isTired { return false }
            }
            end += 1
        }
        return false
    }

    private func meets(_ word: [UInt16], _ first: Part, _ second: Part) -> Bool {
        let overlaps = second.start < first.end
        if dictionary.rules.forbidsRepeated, word[first.start ..< first.end] == word[second.start ..< second.end] { return false }
        if dictionary.rules.forbidsCapitals {
            let edge = word[first.end - 1], next = word[second.start]
            if edge != 0x2D, next != 0x2D, dictionary.rules.letters.isUpper(edge) || dictionary.rules.letters.isUpper(next) { return false }
        }
        if dictionary.rules.forbidsTriple, !overlaps {
            let edge = word[first.end - 1], next = word[second.start]
            if edge == next, first.end - 1 > first.start && word[first.end - 2] == edge || second.start + 1 < second.end && word[second.start + 1] == edge { return false }
        }
        if dictionary.rules.forbidsReplaceable, isReplaceable(word, first.start ..< second.end) { return false }
        guard spend(1 + dictionary.rules.seams.count / 16) else { return false }
        for seam in dictionary.rules.seams where seam.joined.isEmpty {
            guard word[first.start ..< first.end].count >= seam.end.count, word[first.end - seam.end.count ..< first.end].elementsEqual(seam.end),
                  word[second.start ..< second.end].starts(with: seam.start) else { continue }
            if seam.isPlainStem, !first.isPlain { continue }
            if seam.endFlag != 0, !has(first.set, seam.endFlag), !has(first.edges, seam.endFlag) { continue }
            if seam.startFlag != 0, !has(second.set, seam.startFlag), !has(second.edges, seam.startFlag) { continue }
            return false
        }
        return true
    }

    private func allows(_ word: [UInt16], _ parts: [Part]) -> Bool {
        let count = parts.reduce(0) { $0 + (has($1.set, dictionary.rules.compoundRoot) ? 2 : 1) }
        guard dictionary.rules.compoundWords > 0, count > dictionary.rules.compoundWords else { return true }
        return dictionary.rules.syllables > 0 && word.reduce(0) { $0 + (dictionary.rules.vowels.contains($1) ? 1 : 0) } <= dictionary.rules.syllables
    }

    private func isReplaceable(_ word: [UInt16], _ range: Range<Int>) -> Bool {
        guard dictionary.rules.forbidsReplaceable else { return false }
        if let known = checked[range] { return known }
        let answer = hasReplacement(Array(word[range]))
        checked[range] = answer
        return answer
    }

    private func hasReplacement(_ word: [UInt16]) -> Bool {
        dictionary.rules.replacements.matches(in: word) { spend($0) }.contains { entry, start in
            spend() && look(SpellingReplacements.apply(entry, to: word, at: start)).answer == .known
        }
    }

    private static func closure(_ pattern: [SpellingRules.Step], _ states: UInt64) -> UInt64 {
        var result = states
        for state in pattern.indices where result & 1 << UInt64(state) != 0 && pattern[state].isOptional { result |= 1 << UInt64(state + 1) }
        return result
    }

    private func follows(_ word: [UInt16], _ pattern: [SpellingRules.Step], from start: Int, part: Int, states: UInt64) -> Bool {
        guard spend(4), part < Self.mostParts else { return false }
        var end = start + dictionary.rules.compoundLeast
        while end <= word.count {
            var search = StepSearch(dictionary: dictionary, pattern: pattern, states: states, isLast: end == word.count)
            each(word, start ..< end, &search)
            if search.next != 0 {
                let next = Self.closure(pattern, search.next)
                if end == word.count { return start > 0 && next & 1 << UInt64(pattern.count) != 0 }
                if follows(word, pattern, from: end, part: part + 1, states: next) { return true }
            }
            end += 1
        }
        return false
    }

    private struct StepSearch: SpellingSearch {
        let dictionary: LoomSpellingDictionary
        let pattern: [SpellingRules.Step]
        let states: UInt64
        let isLast: Bool
        var next: UInt64 = 0

        mutating func take(_ reading: Reading) -> Bool {
            let set = dictionary.words.flags(reading.word)
            guard reading.prefix < 0, reading.suffix < 0 || isLast, !dictionary.has(set, dictionary.rules.forbidden), !dictionary.has(set, SpellingFlagSets.hidden) else { return false }
            for state in pattern.indices where states & 1 << UInt64(state) != 0 && dictionary.has(set, pattern[state].flag) { next |= 1 << UInt64(pattern[state].repeats ? state : state + 1) }
            return false
        }
    }
}
