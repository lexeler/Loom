import LoomCore

final class PreparedTexts {
    static let smallUnits = 512

    private enum Step {
        case shape([Span])
        case layOut(Typesetter.Key)
        case block([Typesetter.Key])
    }

    private struct Group {
        var steps: [Step]
        var layouts: [TextLayout] = []
        var blocks: [TextBlock] = []
    }

    private var groups: [Int: Group] = [:]

    var held: [Int] { Array(groups.keys) }

    func holds(_ id: Int) -> Bool { groups[id] != nil }

    func add(_ keys: [Typesetter.Key], as id: Int) {
        var steps: [Step] = [], small: [Typesetter.Key] = [], shaped: [[Span]] = []
        for key in keys {
            if key.units < Self.smallUnits {
                small.append(key)
                continue
            }
            let plain = key.unpainted.spans
            if !shaped.contains(plain) {
                shaped.append(plain)
                steps.append(.shape(Self.firstHalf(of: plain)))
            }
            steps += [.layOut(key), .block([key])]
        }
        if !small.isEmpty { steps.append(.block(small)) }
        groups[id] = Group(steps: steps)
    }

    func drop() { groups = [:] }

    func keep(only isWanted: (Int) -> Bool) { groups = groups.filter { isWanted($0.key) } }

    func touch(_ type: Typesetter) {
        for group in groups.values {
            group.layouts.forEach(type.keep)
            group.blocks.forEach(type.keep)
        }
    }

    func run(_ id: Int, budget: Int, _ type: Typesetter) -> Int {
        guard var group = groups[id] else { return 0 }
        let count = min(budget, group.steps.count)
        for step in group.steps.prefix(count) {
            switch step {
            case let .shape(spans): spans.forEach(type.warm)
            case let .layOut(key): group.layouts.append(type.layOut(key))
            case let .block(keys): group.blocks += keys.map(type.block)
            }
        }
        group.steps.removeFirst(count)
        groups[id] = group
        return count
    }

    private static func firstHalf(of spans: [Span]) -> [Span] {
        let half = spans.reduce(0) { $0 + $1.text.utf8.count } / 2
        var units = 0
        return Array(spans.prefix { span in
            units += span.text.utf8.count
            return units <= half
        })
    }
}
