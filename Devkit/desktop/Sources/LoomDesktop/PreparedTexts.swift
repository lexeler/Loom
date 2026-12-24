import LoomCore

final class PreparedTexts {
    static let smallUnits = 512

    private enum Step {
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
        var steps: [Step] = [], small: [Typesetter.Key] = []
        for key in keys {
            if key.units < Self.smallUnits { small.append(key) } else { steps += [.layOut(key), .block([key])] }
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
            case let .layOut(key): group.layouts.append(type.layOut(key))
            case let .block(keys): group.blocks += keys.map(type.block)
            }
        }
        group.steps.removeFirst(count)
        groups[id] = group
        return count
    }
}
