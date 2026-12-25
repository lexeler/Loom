public final class LoomSpellingChecker {
    public typealias Load = (LoomSpellingScript, @escaping ([LoomSpellingDictionary]) -> Void) -> Void
    public typealias Work = (_ find: @escaping @Sendable () -> [String], _ done: @escaping ([String]) -> Void) -> Void

    private static let mostKnown = 4_096

    public var onChange: (() -> Void)?
    public private(set) var revision = 0

    private let load: Load
    private let work: Work
    private let keep: (String) -> Void
    private let service: LoomSpellingService?
    private var served: Set<LoomSpellingScript> = []
    private var answers = SpellingAnswers()
    private var dictionaries: [LoomSpellingScript: [LoomSpellingDictionary]] = [:]
    private var learned: Set<String>
    private var ignored: Set<String> = []
    private var known: [String: Bool] = [:]

    public init(learned: some Sequence<String> = [], keep: @escaping (String) -> Void = { _ in }, work: @escaping Work = { find, done in done(find()) }, service: LoomSpellingService? = nil, load: @escaping Load) {
        self.learned = Set(learned)
        self.keep = keep
        self.work = work
        self.load = load
        self.service = service
        service?.onNews = { [weak self] news in
            guard let self, self.answers.take(news) else { return }
            self.announce()
        }
    }

    public func misspellings(in text: String) -> [Range<Int>] { misspellings(among: LoomSpellingWord.words(in: text)) }

    public func misspellings(among words: [LoomSpellingWord]) -> [Range<Int>] {
        words.flatMap { word -> [Range<Int>] in
            let parts = word.parts.filter { $0.text.utf16.count > 1 }
            if served.contains(word.script) { parts.forEach { _ = accepts($0) } }
            guard !accepts(word) else { return [] }
            let wrong = parts.filter { !accepts($0) }
            return wrong.isEmpty ? [word.range] : wrong.map(\.range)
        }
    }

    public func suggestions(for word: String, limit: Int = 8) -> [String] { finder(word, limit)() }

    public func suggestions(for word: String, limit: Int = 8, isWanted: @escaping @Sendable () -> Bool = { true }, done: @escaping ([String]) -> Void) {
        guard limit > 0, let service, let found = LoomSpellingWord.words(in: word).first, served.contains(found.script) else { return work(finder(word, limit, isWanted), done) }
        service.suggestions(for: found.text, found.script, limit: limit, isWanted: isWanted, done: done)
    }

    public static func merged(_ lists: [[String]], limit: Int) -> [String] {
        var result: [String] = []
        for place in 0 ..< (lists.map(\.count).max() ?? 0) {
            for list in lists where place < list.count && !result.contains(list[place]) { result.append(list[place]) }
        }
        return Array(result.prefix(limit))
    }

    private func finder(_ word: String, _ limit: Int, _ isWanted: @escaping @Sendable () -> Bool = { true }) -> @Sendable () -> [String] {
        guard limit > 0, let word = LoomSpellingWord.words(in: word).first, let dictionaries = dictionaries[word.script] else { return { [] } }
        let text = word.text
        return {
            Self.merged(dictionaries.map { isWanted() ? $0.suggestions(for: text, limit: limit) : [] }, limit: limit)
        }
    }

    public func ignore(_ word: String) {
        guard ignored.insert(plain(word)).inserted else { return }
        changed()
    }

    public func learn(_ word: String) {
        let script = LoomSpellingWord.words(in: word).first?.script, word = plain(word)
        guard learned.insert(word).inserted else { return }
        if let service, let script, served.contains(script) {
            service.learn(word, script) { [keep] in if !$0 { keep(word) } }
        } else {
            keep(word)
        }
        changed()
    }

    private func plain(_ word: String) -> String { LoomSpellingWord.words(in: word).first?.text ?? word }

    private func changed() {
        known = [:]
        announce()
    }

    private func announce() {
        revision += 1
        onChange?()
    }

    private func accepts(_ word: LoomSpellingWord) -> Bool {
        let script = word.script, text = word.text
        if dictionaries[script] == nil {
            dictionaries[script] = []
            load(script) { [weak self] found in
                guard let self, !found.isEmpty || self.service != nil else { return }
                self.dictionaries[script] = found
                if found.isEmpty { self.served.insert(script) }
                self.changed()
            }
        }
        if let service, served.contains(script) {
            if isListed(text) { return true }
            if answers.needs(text) { service.check(text, script) }
            return !answers.wrong.contains(text)
        }
        guard let dictionaries = dictionaries[script], !dictionaries.isEmpty else { return true }
        if let answer = known[text] { return answer }
        let answer = isListed(text) || dictionaries.contains { $0.accepts(text) }
        if known.count >= Self.mostKnown { known = [:] }
        known[text] = answer
        return answer
    }

    private func isListed(_ word: String) -> Bool {
        if ignored.contains(word) || learned.contains(word) { return true }
        guard !learned.isEmpty else { return false }
        let letters = SpellingLetters.usual, units = Array(word.utf16)
        return letters.shape(units) == .title && learned.contains(String(decoding: letters.untitled(units), as: UTF16.self))
    }
}
