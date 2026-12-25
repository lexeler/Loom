#if LOOM_PORTABLE
import CLoomHost
import Foundation
import LoomRenderer
import LoomSpelling

struct SpellingHost {
    var preferred: () -> [String]
    var supported: () -> [String]
    var mistakes: (_ languages: [String], _ words: [String]) -> [Bool]?
    var suggestions: (_ language: String, _ word: String, _ limit: Int) -> [String]
    var learn: (_ language: String, _ word: String) -> Bool
}

struct SpellingTurns {
    var perform: (_ work: @escaping () -> Void) -> Void
    var later: (_ seconds: Double, _ work: @escaping () -> Void) -> Void
    var onMain: (_ work: @escaping () -> Void) -> Void
    var now: () -> Double

    static let atOnce = SpellingTurns(perform: { $0() }, later: { $1() }, onMain: { $0() }, now: { 0 })

    static func background() -> SpellingTurns {
        let queue = DispatchQueue(label: "org.telegram.loom.spelling", qos: .userInitiated, attributes: .concurrent)
        let onMain: (@escaping () -> Void) -> Void = { work in
            DispatchQueue.main.async(execute: work)
            loom_host_signal()
        }
        return SpellingTurns(perform: { work in queue.async { work() } }, later: { seconds, work in queue.asyncAfter(deadline: .now() + seconds) { onMain(work) } }, onMain: onMain,
                             now: { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 })
    }
}

final class SystemSpelling: LoomSpellingService {
    static let pause = 0.04
    static let mostWords = 256
    static let languagesLast = 60.0
    static let failurePause = 30.0
    static let longestSearch = 4.0

    private typealias Word = (text: String, script: LoomSpellingScript)

    struct Languages: Equatable {
        let own: [String], supported: [String]

        init(_ host: SpellingHost, _ environment: [String: String]) {
            supported = host.supported()
            own = supported.isEmpty ? [] : Speller.languages(environment, system: host.preferred())
        }

        func chosen(_ script: LoomSpellingScript) -> [String] {
            let names = Dictionary(supported.map { ($0.replacingOccurrences(of: "-", with: "_"), $0) }, uniquingKeysWith: { first, _ in first })
            return Speller.choose(from: names, for: script, languages: own)
        }
    }

    var onNews: ((LoomSpellingNews) -> Void)?
    private(set) var languages: Languages?
    var hasFailed: Bool { failedAt > -.infinity }
    private let host: SpellingHost
    private let turns: SpellingTurns
    private let environment: [String: String]
    private var waiting: [Word] = []
    private var right: [String] = []
    private var wrong: [String] = []
    private var isArmed = false
    private var isWorking = false
    private var readAt = -Double.infinity
    private var failedAt = -Double.infinity

    init(_ host: SpellingHost, turns: SpellingTurns = .background(), environment: [String: String] = [:]) {
        self.host = host
        self.turns = turns
        self.environment = environment
    }

    func check(_ word: String, _ script: LoomSpellingScript) {
        waiting.append((word, script))
        arm()
    }

    private func arm() {
        guard !isArmed else { return }
        isArmed = true
        turns.later(Self.pause) { [weak self] in self?.tick() }
    }

    private func tick() {
        isArmed = false
        if !isWorking, !waiting.isEmpty { work() }
        guard !isWorking, waiting.isEmpty else { return arm() }
        guard !right.isEmpty || !wrong.isEmpty else { return }
        let news = LoomSpellingNews.checked(right: right, wrong: wrong)
        (right, wrong) = ([], [])
        onNews?(news)
    }

    private func work() {
        let words = Array(waiting.prefix(Self.mostWords)), now = turns.now()
        waiting.removeFirst(words.count)
        guard now - failedAt >= Self.failurePause else {
            onNews?(.failed(words.map(\.text)))
            return
        }
        isWorking = true
        let known = now - readAt < Self.languagesLast ? languages : nil
        turns.perform { [host, environment, turns, weak self] in
            let languages = known ?? Languages(host, environment)
            var right: [String] = [], wrong: [String] = [], failed: [String] = []
            for (script, words) in Dictionary(grouping: words, by: \.script) {
                let texts = words.map(\.text), chosen = languages.chosen(script)
                if chosen.isEmpty {
                    right += texts
                } else if let mistakes = host.mistakes(chosen, texts), mistakes.count == texts.count {
                    for (text, isMistake) in zip(texts, mistakes) {
                        if isMistake { wrong.append(text) } else { right.append(text) }
                    }
                } else {
                    failed += texts
                }
            }
            turns.onMain { self?.finish(languages, isNew: known == nil, right, wrong, failed) }
        }
    }

    private func finish(_ found: Languages, isNew: Bool, _ right: [String], _ wrong: [String], _ failed: [String]) {
        isWorking = false
        if isNew {
            let changed = languages != nil && languages != found
            languages = found
            readAt = turns.now()
            if changed {
                (self.right, self.wrong) = ([], [])
                onNews?(.changed)
            }
        }
        self.right += right
        self.wrong += wrong
        guard !failed.isEmpty else { return }
        failedAt = turns.now()
        readAt = -.infinity
        onNews?(.failed(failed))
    }

    func suggestions(for word: String, _ script: LoomSpellingScript, limit: Int, isWanted: @escaping @Sendable () -> Bool, done: @escaping ([String]) -> Void) {
        var done: (([String]) -> Void)? = done
        func finish(_ guesses: [String]) {
            done?(guesses)
            done = nil
        }
        let chosen = languages?.chosen(script) ?? []
        turns.perform { [host, turns] in
            let lists = chosen.map { isWanted() ? host.suggestions($0, word, limit) : [] }
            turns.onMain { finish(LoomSpellingChecker.merged(lists, limit: limit)) }
        }
        if done != nil { turns.later(Self.longestSearch) { finish([]) } }
    }

    func learn(_ word: String, _ script: LoomSpellingScript, done: @escaping (Bool) -> Void) {
        guard let language = languages?.chosen(script).first else { return done(false) }
        turns.perform { [host, turns] in
            let isKept = host.learn(language, word)
            turns.onMain { done(isKept) }
        }
    }
}

#if os(Windows)
extension SpellingHost {
    static let windows = SpellingHost(
        preferred: { read(8_192) { loom_spelling_languages_read(true, &$0, $0.count) } },
        supported: { read(8_192) { loom_spelling_languages_read(false, &$0, $0.count) } },
        mistakes: { languages, words in
            var wrong = [Bool](repeating: false, count: words.count)
            return loom_spelling_check_words(languages.joined(separator: "\n"), words.joined(separator: "\n"), &wrong, wrong.count) ? wrong : nil
        },
        suggestions: { language, word, limit in read(4_096) { loom_spelling_guess_read(language, word, limit, &$0, $0.count) } },
        learn: { loom_spelling_learn($0, $1) })

    private static func read(_ size: Int, _ fill: (inout [UInt8]) -> Int) -> [String] {
        var text = [UInt8](repeating: 0, count: size)
        let length = fill(&text)
        return String(decoding: text.prefix(length), as: UTF8.self).split(separator: "\n").map(String.init)
    }
}
#endif
#endif
