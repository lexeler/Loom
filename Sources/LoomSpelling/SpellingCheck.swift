extension LoomSpellingDictionary {
    static let mostBreaks = 24
    static let deepestBreak = 8

    public func accepts(_ word: String) -> Bool { SpellingReader(self).accepts(Array(word.utf16)) }
}

extension SpellingReader {
    func accepts(_ source: [UInt16]) -> Bool {
        rest()
        guard source.count <= LoomSpellingDictionary.longestWord else { return true }
        var word = dictionary.rules.input.apply(source)
        dictionary.rules.ignored.remove(from: &word)
        let dots = word.reversed().prefix { $0 == 0x2E }.count
        let bare = Array(word.dropLast(dots))
        if bare.isEmpty || Self.isNumber(bare) { return true }
        switch verdict(bare, dots: dots) {
        case .known: return true
        case .forbidden: return false
        case .unknown: return splits(bare) || isTired
        }
    }

    private static func isNumber(_ word: [UInt16]) -> Bool {
        var digits = false, joiner = true
        for (index, letter) in word.enumerated() {
            if SpellingLetters.isDigit(letter) {
                (digits, joiner) = (true, false)
            } else if letter == 0x2E || letter == 0x2C || letter == 0x2D, !joiner || letter == 0x2D && index == 0 {
                joiner = true
            } else {
                return false
            }
        }
        return digits && !joiner
    }

    func verdict(_ word: [UInt16], dots: Int = 0) -> Answer {
        guard spend(4 + word.count) else { return .unknown }
        let shape = dictionary.rules.letters.shape(word)
        func simple(_ word: [UInt16], capitals: Bool = false) -> (answer: Answer, reading: Reading?) {
            let found = look(word, capitals: capitals)
            if found.answer != .unknown || dots == 0 { return found }
            return look(word + [0x2E], capitals: capitals)
        }

        switch shape {
        case .lower, .mixed, .mixedTitle:
            let found = simple(word)
            if found.answer != .unknown { return found.answer }
            return joins(word, capital: shape == .mixedTitle) ? .known : .unknown
        case .title, .upper:
            let isUpper = shape == .upper
            let found = simple(word, capitals: isUpper)
            if found.answer != .unknown { return found.answer }
            if joins(word, capital: true) { return .known }
            if isUpper {
                let answer = afterApostrophe(word)
                if answer != .unknown { return answer }
                if dictionary.rules.checksSharps, sharpened(word) { return .known }
            }
            let low = dictionary.rules.letters.lower(word)
            if isUpper {
                let title = dictionary.rules.letters.title(low), found = simple(title, capitals: true)
                if found.answer == .forbidden { return .forbidden }
                if found.answer == .known, !keepsCase(found.reading) || dictionary.rules.checksSharps && !low.contains(0xDF) { return .known }
                if joins(title, capital: true) { return .known }
            }
            let plain = simple(low)
            if plain.answer == .forbidden { return .forbidden }
            if plain.answer == .known {
                guard keepsCase(plain.reading) else { return .known }
                return dictionary.rules.checksSharps && low.contains(0xDF) && !(isUpper && word.contains(0xDF)) ? .known : .unknown
            }
            return joins(low, capital: true) ? .known : .unknown
        }
    }

    private func afterApostrophe(_ word: [UInt16]) -> Answer {
        guard let at = word.firstIndex(where: { $0 == 0x27 || $0 == 0x2019 }), at > 0, at + 1 < word.count else { return .unknown }
        let low = dictionary.rules.letters.lower(word)
        let head = Array(low[...at]), tail = dictionary.rules.letters.title(Array(low[(at + 1)...]))
        let found = look(head + tail, capitals: true).answer
        return found != .unknown ? found : look(dictionary.rules.letters.title(head) + tail, capitals: true).answer
    }

    private func sharpened(_ word: [UInt16]) -> Bool {
        let low = dictionary.rules.letters.lower(word)
        let pairs = low.indices.dropLast().filter { low[$0] == 0x73 && low[$0 + 1] == 0x73 }.prefix(5)
        guard !pairs.isEmpty else { return false }
        for mask in 1 ..< 1 << pairs.count {
            var made: [UInt16] = [], at = 0
            while at < low.count {
                if let number = pairs.firstIndex(of: at), mask & 1 << (number - pairs.startIndex) != 0 {
                    made.append(0xDF)
                    at += 2
                } else {
                    made.append(low[at])
                    at += 1
                }
            }
            guard made.count + mask.nonzeroBitCount == low.count else { continue }
            if look(made).answer == .known || look(dictionary.rules.letters.title(made)).answer == .known || joins(made, capital: true) { return true }
        }
        return false
    }

    private func splits(_ word: [UInt16], depth: Int = 0) -> Bool {
        guard !dictionary.rules.breaks.isEmpty, depth < LoomSpellingDictionary.deepestBreak, spend(16 + dictionary.rules.breaks.count * word.count / 4) else { return false }
        for rule in dictionary.rules.breaks where rule.letters.count < word.count {
            if rule.place == .start, word.starts(with: rule.letters), whole(Array(word.dropFirst(rule.letters.count)), depth) { return true }
            if rule.place == .end, word.suffix(rule.letters.count).elementsEqual(rule.letters), whole(Array(word.dropLast(rule.letters.count)), depth) { return true }
        }
        let cuts = dictionary.rules.breaks.filter { $0.place == .middle && !$0.letters.isEmpty }.flatMap { rule in
            (1 ..< max(1, word.count - rule.letters.count)).filter { word[$0...].starts(with: rule.letters) }.map { ($0, $0 + rule.letters.count) }
        }.sorted { $0.0 < $1.0 }.prefix(LoomSpellingDictionary.mostBreaks)
        guard !cuts.isEmpty else { return false }
        var starts = [0]
        for (end, next) in cuts {
            if starts.contains(where: { $0 < end && verdict(Array(word[$0 ..< end])) == .known || $0 < end && Self.isNumber(Array(word[$0 ..< end])) }) { starts.append(next) }
            if isTired { return false }
        }
        return starts.dropFirst().contains { $0 < word.count && (verdict(Array(word[$0...])) == .known || Self.isNumber(Array(word[$0...]))) }
    }

    private func whole(_ word: [UInt16], _ depth: Int) -> Bool { !word.isEmpty && (verdict(word) == .known || splits(word, depth: depth + 1)) }
}
