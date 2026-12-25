import Foundation
import LoomCore

public struct LoomInputToken: Equatable {
    public var id: Int64
    public var title: String

    public init(id: Int64, title: String) {
        self.id = id
        self.title = title
    }

    static func list(_ value: Value) -> [LoomInputToken] {
        LoomTokenFlow.read(value).map { LoomInputToken(id: Int64($0.id), title: $0.title) }
    }
}

struct LoomTokenChange: Equatable {
    let added: [LoomInputToken]
    let rearranged: Bool

    init(from tokens: [LoomInputToken], to list: [LoomInputToken]) {
        let known = Set(tokens.map(\.id))
        added = list.filter { !known.contains($0.id) }
        let unique = Set(list.map(\.id)).count == list.count && known.count == tokens.count
        rearranged = unique && tokens.count + added.count == list.count && tokens + added != list
    }

    static func removed(from tokens: [LoomInputToken], to list: [LoomInputToken]) -> [LoomInputToken] {
        let kept = Set(list.map(\.id))
        return tokens.filter { !kept.contains($0.id) }
    }
}

struct LoomTokenFieldState {
    enum TextChange: Equatable { case none, show, report }

    private(set) var tokens: [LoomInputToken] = []
    private var failed: [Int64] = []
    private var text = ""

    mutating func typed(_ text: String) -> Bool {
        guard text != self.text else { return false }
        self.text = text
        return true
    }

    mutating func removed(leaving list: [LoomInputToken]) -> [LoomInputToken] {
        let gone = LoomTokenChange.removed(from: tokens, to: list)
        tokens = list
        return gone
    }

    mutating func update(tokens value: Value) -> [LoomInputToken]? {
        let list = LoomInputToken.list(value)
        guard list != tokens else { return nil }
        tokens = list
        return list
    }

    mutating func update(failed value: Value) -> [Int64]? {
        let failed = (value.asList ?? []).compactMap { $0.asInt.map(Int64.init) }
        guard failed != self.failed else { return nil }
        self.failed = failed
        return failed
    }

    mutating func update(text: String, shown: String) -> TextChange {
        if typed(text) { return text == shown ? .none : .show }
        return text == shown ? .none : .report
    }
}
