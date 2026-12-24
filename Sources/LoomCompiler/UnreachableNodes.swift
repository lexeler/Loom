import LoomCore

extension Codegen {
    mutating func removeUnreachableNodes(from root: Int32) -> (root: Int32, names: [Node]) {
        let removed: Int32 = -1, reached: Int32 = 0
        var places = [Int32](repeating: removed, count: nodes.count)
        var queue = [root]
        places[Int(root)] = reached
        while let index = queue.popLast() {
            for child in nodes[Int(index)].children where places[Int(child)] == removed {
                places[Int(child)] = reached
                queue.append(child)
            }
        }
        var count = 0
        for index in places.indices where places[index] == reached {
            places[index] = Int32(count)
            if index != count { nodes.swapAt(index, count) }
            count += 1
        }
        let names = names(after: count)
        if count < nodes.count {
            nodes.removeLast(nodes.count - count)
            for index in nodes.indices { nodes[index].children.renumber(places) }
            if let map = sourceMap {
                sourceMap = [:]
                for (index, start) in map where places[Int(index)] != removed { sourceMap?[places[Int(index)]] = start }
            }
        }
        recorder.nameNodes(places, count: count)
        return (places[Int(root)], names)
    }

    private func names(after count: Int) -> [Node] {
        [PropKey.id, .accessibilityRole].flatMap { key -> [Node] in
            func text(_ node: Node) -> String? {
                guard case let .constant(.string(text))? = node.prop(key), !text.isEmpty else { return nil }
                return text
            }
            var hidden = Set(nodes[count...].compactMap(text))
            if !hidden.isEmpty { hidden.subtract(nodes[..<count].compactMap(text)) }
            return hidden.sorted().map { Node(kind: .vstack, props: [Prop(key, .constant(.string($0)))], children: []) }
        }
    }
}

extension SymbolRecorder {
    func nameNodes(_ places: [Int32], count: Int) {
        symbols.nodeCalls.reserveCapacity(count)
        for (index, call) in nodeCalls.enumerated() where call >= 0 && places[index] >= 0 { symbols.nodeCalls[places[index]] = call }
        symbols.nodeSites.reserveCapacity(min(count, nodeSites.count))
        for (index, site) in nodeSites where places[Int(index)] >= 0 { symbols.nodeSites[places[Int(index)]] = site }
    }
}
