struct SpellingReplacements: Sendable {
    private(set) var entries: [SpellingRules.Replacement] = []
    private var byFirst: [UInt16: [Int]] = [:]

    var count: Int { entries.count }

    mutating func append(_ entry: SpellingRules.Replacement) { entries.append(entry) }

    mutating func index() { byFirst = Dictionary(grouping: entries.indices) { entries[$0].from[0] } }

    func matches(in word: [UInt16], spend: (Int) -> Bool) -> [(entry: SpellingRules.Replacement, start: Int)] {
        var found: [(Int, Int)] = []
        for start in word.indices {
            guard let near = byFirst[word[start]] else { continue }
            guard spend(near.count) else { break }
            for index in near {
                let entry = entries[index]
                guard word[start...].starts(with: entry.from), !entry.atStart || start == 0, !entry.atEnd || start + entry.from.count == word.count else { continue }
                found.append((index, start))
            }
        }
        return found.sorted { $0 < $1 }.map { (entries[$0.0], $0.1) }
    }

    static func apply(_ entry: SpellingRules.Replacement, to word: [UInt16], at start: Int) -> [UInt16] {
        Array(word[..<start]) + entry.to + Array(word[(start + entry.from.count)...])
    }
}

struct SpellingRelations: Sendable {
    private var groups: [[[UInt16]]] = []
    private var byFirst: [UInt16: [(group: Int, member: Int)]] = [:]

    var count: Int { groups.count }

    mutating func append(_ group: [[UInt16]]) { groups.append(group) }

    mutating func index() {
        for group in groups.indices {
            for member in groups[group].indices { byFirst[groups[group][member][0], default: []].append((group, member)) }
        }
    }

    func others(in word: [UInt16], at start: Int) -> [(length: Int, other: [UInt16])] {
        (byFirst[word[start]] ?? []).flatMap { group, member -> [(length: Int, other: [UInt16])] in
            let letters = groups[group][member]
            guard word[start...].starts(with: letters) else { return [] }
            return groups[group].filter { $0 != letters }.map { (letters.count, $0) }
        }
    }
}

struct SpellingIgnored: Sendable {
    private var letters: [Bool] = []

    init(_ list: [UInt16] = []) {
        guard !list.isEmpty else { return }
        letters = Array(repeating: false, count: 1 << 16)
        for letter in list { letters[Int(letter)] = true }
    }

    func remove(from word: inout [UInt16]) {
        guard !letters.isEmpty else { return }
        var end = 0
        for at in word.indices where !letters[Int(word[at])] {
            if end < at { word[end] = word[at] }
            end += 1
        }
        if end < word.count { word.removeLast(word.count - end) }
    }
}
