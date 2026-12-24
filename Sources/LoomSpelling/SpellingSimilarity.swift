struct SpellingSimilarity {
    private static let mostRoots = 80
    private static let mostForms = 6_000
    private static let effort = 3_000_000
    static let longest = 48
    private static let commonLetters = 0x600

    private let rules: SpellingRules
    private let words: SpellingWords
    private let flags: SpellingFlagTable
    private let wanted: [UInt16]

    init(_ dictionary: LoomSpellingDictionary, _ wanted: [UInt16]) { (rules, words, flags, self.wanted) = (dictionary.rules, dictionary.words, dictionary.flags, wanted) }

    func nearest(_ limit: Int, unlike: Set<[UInt16]>) -> [[UInt16]] {
        let reach = min(4, max(1, (wanted.count + 1) / 3))
        var best: [(word: [UInt16], cost: Int)] = [], seen = unlike, left = Self.mostForms, work = Self.effort, rows: [Int] = []
        func fits(_ length: Int) -> Bool { abs(length - wanted.count) <= reach }
        func offer(_ word: [UInt16]) {
            left -= 1
            let most = best.count < limit ? reach * 5 : min(reach * 5, ((best.last?.cost ?? 0) - 1) / 2)
            guard fits(word.count), let cost = distance(word, within: most, &rows) else { return }
            let place = best.firstIndex { $0.cost > cost } ?? best.count
            guard place < limit, seen.insert(word).inserted else { return }
            best.insert((word, cost), at: place)
            if best.count > limit { best.removeLast() }
        }
        for root in roots() {
            let word = Array(words[root])
            offer(word)
            for flag in flags.flags(words.flags(root)) {
                for index in rules.suffixes.byFlag[flag] ?? [] {
                    work -= 1
                    guard left > 0, work > 0 else { break }
                    let affix = rules.suffixes.affixes[index]
                    guard fits(word.count - affix.strip.count + affix.add.count), let form = rules.suffixes.added(index, atEndOf: word) else { continue }
                    offer(form)
                }
                for index in rules.prefixes.byFlag[flag] ?? [] {
                    work -= 1
                    guard left > 0, work > 0 else { break }
                    let affix = rules.prefixes.affixes[index]
                    guard fits(word.count - affix.strip.count + affix.add.count), let form = rules.prefixes.added(index, atStartOf: word) else { continue }
                    offer(form)
                }
            }
            if left <= 0 || work <= 0 { break }
        }
        return best.map(\.word)
    }

    private func roots() -> [Int] {
        var places: [UInt16: Int] = [:], follows = [UInt64](repeating: 0, count: wanted.count + 1), mask: UInt64 = 0
        for letter in wanted {
            mask |= 1 << UInt64(letter & 63)
            if places[letter] == nil { places[letter] = places.count + 1 }
        }
        let goal = wanted.map { places[$0] ?? 0 }
        for (first, second) in zip(goal, goal.dropFirst()) { follows[first] |= 1 << UInt64(second) }
        func describe(_ raw: UInt16) -> (strange: UInt64, place: Int) {
            let letter = rules.letters.lower(raw)
            return (1 << UInt64(letter & 63) & ~mask, places[letter] ?? 0)
        }
        let common = (0 ..< Self.commonLetters).map { describe(UInt16($0)) }
        func traits(_ letter: UInt16) -> (strange: UInt64, place: Int) { Int(letter) < common.count ? common[Int(letter)] : describe(letter) }
        var ranked: [(word: Int, score: Int)] = [], floor = 0
        for index in 0 ..< words.count {
            let word = words[index]
            guard word.count <= wanted.count + 3, word.count + 8 >= wanted.count else { continue }
            var strange: UInt64 = 0
            for letter in word { strange |= traits(letter).strange }
            guard strange.nonzeroBitCount <= 2, !flags.contains(words.flags(index), SpellingFlagSets.hidden) else { continue }
            var score = 0, last = 0, same = true
            for (offset, letter) in word.enumerated() {
                let place = traits(letter).place
                if follows[last] & 1 << UInt64(place) != 0 { score += 3 }
                if same, offset < goal.count, goal[offset] == place { score += 1 } else { same = false }
                last = place
            }
            score = score * 4 - abs(word.count - wanted.count) * 2 - max(0, word.count - wanted.count) * 2
            guard score > floor else { continue }
            ranked.append((index, score))
            if ranked.count >= Self.mostRoots * 4 {
                ranked.sort { $0.score == $1.score ? $0.word < $1.word : $0.score > $1.score }
                ranked.removeLast(ranked.count - Self.mostRoots)
                floor = ranked.last?.score ?? 0
            }
        }
        return ranked.sorted { $0.score == $1.score ? $0.word < $1.word : $0.score > $1.score }.prefix(Self.mostRoots).map(\.word)
    }

    private func distance(_ raw: [UInt16], within limit: Int, _ rows: inout [Int]) -> Int? {
        let word = rules.letters.lower(raw), width = word.count + 1
        if rows.count < width * 3 { rows = Array(repeating: 0, count: width * 3) }
        for j in 0 ..< width { rows[j] = j * 4 }
        for (i, letter) in wanted.enumerated() {
            let before = (i + 2) % 3 * width, row = i % 3 * width, next = (i + 1) % 3 * width
            var least = (i + 1) * 4
            rows[next] = least
            for (j, other) in word.enumerated() {
                var cost = min(rows[row + j] + (letter == other ? 0 : 5), rows[row + j + 1] + 4, rows[next + j] + 4)
                if i > 0, j > 0, letter == word[j - 1], wanted[i - 1] == other { cost = min(cost, rows[before + j - 1] + 4) }
                rows[next + j + 1] = cost
                least = min(least, cost)
            }
            guard least <= limit + 5 else { return nil }
        }
        let cost = rows[wanted.count % 3 * width + word.count]
        guard cost <= limit else { return nil }
        return cost * 2 + (word.first == wanted.first ? 0 : 3)
    }
}
