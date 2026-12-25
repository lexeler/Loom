@testable import LoomSpelling
import XCTest

final class SpellingIndexTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }

        mutating func number(_ range: Range<Int>) -> Int { Int.random(in: range, using: &self) }

        mutating func word(_ letters: String, _ lengths: Range<Int>) -> [UInt16] {
            let units = Array(letters.utf16)
            return (0 ..< number(lengths)).map { _ in units[number(0 ..< units.count)] }
        }
    }

    private func text(_ word: some Sequence<UInt16>) -> String { String(decoding: Array(word), as: UTF16.self) }

    func testARollingHashIsTheHashOfTheWholeWord() {
        var dice = Dice(state: 0x5EED)
        for _ in 0 ..< 500 {
            let word = dice.word("abжé'", 0 ..< 12), end = dice.word("abжé'", 0 ..< 6), cut = dice.number(0 ..< word.count + 1)
            var hash = SpellingHash(word, word.indices)
            for letter in word[cut...].reversed() { hash.remove(letter) }
            XCTAssertEqual(hash.value, SpellingHash(word, 0 ..< cut).value)
            let joined = Array(word[..<cut]) + end
            XCTAssertEqual(hash.followed(by: SpellingTail(end, end.indices)).value, SpellingHash(joined, joined.indices).value)
        }
    }

    func testWordsAreFoundInTheirOrder() {
        var dice = Dice(state: 0xBEE), list = SpellingWordList(0), plain = (0 ..< 3_000).map { _ in dice.word("abcAш", 2 ..< 7) }
        plain += Array(repeating: [0x7A], count: 70)
        for (index, word) in plain.enumerated() { list.append(word, UInt32(index)) }
        let words = SpellingWords(list)
        XCTAssertEqual(words.count, plain.count)
        for _ in 0 ..< 2_000 {
            let word = dice.word("abcAш", 0 ..< 7), cut = dice.number(0 ..< word.count + 1), end = Array(word[cut...])
            var steps = 0, found: [Int] = []
            while let next = words.next(SpellingHash(word, word.indices), &steps, word, 0 ..< cut, end, end.indices) { found.append(next) }
            XCTAssertEqual(found, plain.indices.filter { plain[$0] == word }, text(word))
        }
        var steps = 0, homonyms: [Int] = []
        while let next = words.next(SpellingHash([0x7A], 0 ..< 1), &steps, [0x7A], 0 ..< 1, [], 0 ..< 0) { homonyms.append(next) }
        XCTAssertEqual(homonyms, Array(3_000 ..< 3_064))
    }

    func testFlagSetsAtWordBoundaries() {
        let first = Array("go".utf16), second = Array("поехали".utf16)
        let limit = UInt32.max >> 4
        for flags in [UInt32(0), limit, limit + 1, UInt32.max] {
            var list = SpellingWordList(0)
            list.append(first, flags)
            list.append(second, 5)
            list.append(first, 9)
            let words = SpellingWords(list)
            XCTAssertEqual(words.count, 3)
            XCTAssertEqual((0 ..< words.count).map { Array(words[$0]) }, [first, second, first])
            XCTAssertEqual((0 ..< words.count).map { words.flags($0) }, [flags, 5, 9])
            XCTAssertTrue(words.contains(second))
            let hash = SpellingHash(first, first.indices)
            var steps = 0
            XCTAssertEqual(words.next(hash, &steps, first, 0 ..< 1, first, 1 ..< 2), 0)
            XCTAssertEqual(words.next(hash, &steps, first, 0 ..< 1, first, 1 ..< 2), 2)
            XCTAssertNil(words.next(hash, &steps, first, 0 ..< 1, first, 1 ..< 2))
        }
    }

    func testWordOffsetsAcrossPowersOfTwo() {
        var list = SpellingWordList(0)
        XCTAssertEqual(SpellingWords(list).count, 0)
        for length in 1 ... 65 {
            list.append([UInt16(length)], UInt32(length))
            let words = SpellingWords(list)
            XCTAssertEqual(Array(words[length - 1]), [UInt16(length)])
            XCTAssertEqual(words.flags(length - 1), UInt32(length))
        }
    }

    func testWordsOfTheSameMarkStayApart() {
        let word: [UInt16] = [0x61, 0x62], hash = SpellingHash(word, word.indices)
        var list = SpellingWordList(0), alike = 0
        list.append(word, 0)
        let words = SpellingWords(list)
        for letter in 0 ..< UInt16.max {
            for other in [[0x61, letter], [letter, 0x62]] where other != word {
                let found = SpellingHash(other, other.indices)
                guard found.mark == hash.mark, found.slot & 15 == hash.slot & 15 else { continue }
                var steps = 0
                XCTAssertNil(words.next(found, &steps, other, 0 ..< 1, other, 1 ..< 2))
                alike += 1
            }
        }
        XCTAssertGreaterThan(alike, 4)
    }

    func testManyLinksStayApart() {
        var links = SpellingLinks(), plain: [Int: Int] = [:]
        for node in 0 ..< 400 {
            for letter in 0 ..< 5 where (node + letter) % 3 != 0 {
                links.insert(plain.count + 1, after: node, UInt16(0x61 + letter))
                plain[node * 5 + letter] = plain.count + 1
            }
        }
        for node in 0 ..< 401 {
            for letter in 0 ..< 5 { XCTAssertEqual(links.node(after: node, UInt16(0x61 + letter)), plain[node * 5 + letter]) }
        }
    }

    func testAffixesAreListedByTheirFlags() {
        var dice = Dice(state: 0xAFF1), list = SpellingAffixList()
        for _ in 0 ..< 400 {
            list.append(flag: UInt16(dice.number(1 ..< 9)), crosses: true, strip: dice.word("ab", 0 ..< 3), add: dice.word("abc", 0 ..< 4), next: SpellingFlagSets.none, condition: [0x2E], .utf8)
        }
        let tree = SpellingAffixTree(list, atEnd: true, continued: Array(repeating: false, count: 9))
        for flag in UInt16(0) ..< 10 { XCTAssertEqual(tree.byFlag[flag] ?? [], tree.affixes.indices.filter { tree.affixes[$0].flag == flag }) }
    }

    func testFlagsOfASet() {
        var dice = Dice(state: 0xF1A6), sets = SpellingFlagSets()
        let lists = (0 ..< 300).map { _ in (0 ..< dice.number(0 ..< 9)).map { _ in UInt16(dice.number(0 ..< 200) * 32) } }, numbers = lists.map { sets.insert($0) }, table = SpellingFlagTable(sets)
        for (list, number) in zip(lists, numbers) {
            XCTAssertEqual(Array(table.flags(number)), Set(list).subtracting([0]).sorted())
            for flag in stride(from: UInt16(0), to: 6_400, by: 32) { XCTAssertEqual(table.contains(number, flag), flag != 0 && list.contains(flag)) }
            XCTAssertFalse(table.contains(number, 64 * 100 + 33))
        }
    }

    private struct Ending {
        let flag: Character
        let strip: String
        let add: String
        let last: Set<Character>
        let next: Set<Character>
        let crosses: Bool

        func apply(_ word: String) -> String? {
            guard word.count > strip.count, word.hasSuffix(strip), let letter = word.last, last.contains(letter) else { return nil }
            return word.dropLast(strip.count) + add
        }
    }

    private struct Start {
        let flag: Character
        let add: String
        let next: Set<Character>
        let crosses: Bool
    }

    private func forms(of stem: String, _ flags: Set<Character>, _ endings: [Ending], _ starts: [Start]) -> [String] {
        func ended(by allowed: Set<Character>) -> [(word: String, flags: Set<Character>, crosses: Bool)] {
            endings.filter { allowed.contains($0.flag) }.flatMap { ending -> [(String, Set<Character>, Bool)] in
                guard let one = ending.apply(stem) else { return [] }
                let more = endings.filter { ending.next.contains($0.flag) }.compactMap { other in other.apply(one).map { ($0, flags.union(ending.next).union(other.next), ending.crosses && other.crosses) } }
                return [(one, flags.union(ending.next), ending.crosses)] + more
            }
        }
        var result = [stem] + ended(by: flags).map(\.word)
        for start in starts {
            if flags.contains(start.flag) { result.append(start.add + stem) }
            if start.crosses { result += ended(by: flags.union(start.next)).filter { $0.crosses && $0.flags.contains(start.flag) }.map { start.add + $0.word } }
        }
        return result
    }

    func testARandomDictionaryAcceptsExactlyItsForms() throws {
        var dice = Dice(state: 0xF0F5), known = 0
        for _ in 0 ..< 40 {
            var endings: [Ending] = [], starts: [Start] = [], stems: [String: Set<Character>] = [:]
            for flag in "ABCD" {
                let crosses = dice.number(0 ..< 4) > 0
                for _ in 0 ..< dice.number(1 ..< 5) {
                    let strip = text(dice.word("ab", 0 ..< 2)), last = strip.isEmpty ? Set(text(dice.word("abc", 1 ..< 3))) : Set(strip)
                    endings.append(Ending(flag: flag, strip: strip, add: text(dice.word("abc", 1 ..< 3)), last: last, next: Set(text(dice.word("ABCDPQ", 0 ..< 3))), crosses: crosses))
                }
            }
            for flag in "PQ" { starts.append(Start(flag: flag, add: text(dice.word("abc", 1 ..< 3)), next: Set(text(dice.word("ABCD", 0 ..< 2))), crosses: dice.number(0 ..< 4) > 0)) }
            for _ in 0 ..< 12 { stems[text(dice.word("abc", 1 ..< 5))] = Set(text(dice.word("ABCDPQ", 0 ..< 4))) }
            let forms = Set(stems.flatMap { self.forms(of: $0, $1, endings, starts) })
            func table(_ name: String, _ flag: Character, _ crosses: Bool, _ rows: [String]) -> String {
                "\(name) \(flag) \(crosses ? "Y" : "N") \(rows.count)\n" + rows.map { "\(name) \(flag) \($0)\n" }.joined()
            }
            func flags(_ set: Set<Character>) -> String { set.isEmpty ? "" : "/" + String(set.sorted()) }
            let rules = "ABCD".map { flag in
                let own = endings.filter { $0.flag == flag }
                return table("SFX", flag, own[0].crosses, own.map { "\($0.strip.isEmpty ? "0" : $0.strip) \($0.add)\(flags($0.next)) [\(String($0.last.sorted()))]" })
            } + starts.map { table("PFX", $0.flag, $0.crosses, ["0 \($0.add)\(flags($0.next)) ."]) }
            let dictionary = try SpellingSamples.dictionary("SET UTF-8\n" + rules.joined(), stems.map { "\($0)\(flags($1))\n" }.joined())
            for word in forms.union((0 ..< 800).map { _ in text(dice.word("abc", 1 ..< 9)) }) { XCTAssertEqual(dictionary.accepts(word), forms.contains(word), "\(word)\n\(rules.joined())\(stems)") }
            known += forms.count
        }
        XCTAssertGreaterThan(known, 1_000)
    }
}
