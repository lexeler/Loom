public enum LoomSpellingNews: Equatable, Sendable {
    case checked(right: [String], wrong: [String])
    case failed([String])
    case changed
}

public protocol LoomSpellingService: AnyObject {
    var onNews: ((LoomSpellingNews) -> Void)? { get set }
    func check(_ word: String, _ script: LoomSpellingScript)
    func suggestions(for word: String, _ script: LoomSpellingScript, limit: Int, isWanted: @escaping @Sendable () -> Bool, done: @escaping ([String]) -> Void)
    func learn(_ word: String, _ script: LoomSpellingScript, done: @escaping (Bool) -> Void)
}

struct SpellingAnswers {
    static let mostRight = 16_384
    static let mostWrong = 16_384

    private var right: Set<String> = []
    private var older: Set<String> = []
    private var asked: Set<String> = []
    private(set) var wrong: Set<String> = []

    mutating func needs(_ word: String) -> Bool {
        guard !right.contains(word), !wrong.contains(word) else { return false }
        if older.contains(word) {
            keep(word)
            return false
        }
        return asked.insert(word).inserted
    }

    mutating func take(_ news: LoomSpellingNews) -> Bool {
        switch news {
        case let .checked(right, wrong):
            asked.subtract(right)
            asked.subtract(wrong)
            right.forEach { keep($0) }
            let known = self.wrong.count
            for word in wrong where self.wrong.count < Self.mostWrong { self.wrong.insert(word) }
            return self.wrong.count > known
        case let .failed(words):
            asked.subtract(words)
            return false
        case .changed:
            self = SpellingAnswers()
            return true
        }
    }

    private mutating func keep(_ word: String) {
        if right.count >= Self.mostRight { (older, right) = (right, []) }
        right.insert(word)
    }
}
