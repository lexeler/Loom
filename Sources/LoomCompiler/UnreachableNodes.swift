import LoomCore

extension Codegen {
    mutating func removeUnreachableNodes(from root: Int32) -> Int32 {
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
        if count < nodes.count {
            nodes.removeLast(nodes.count - count)
            for index in nodes.indices { nodes[index].children.renumber(places) }
            if let map = sourceMap {
                sourceMap = [:]
                for (index, start) in map where places[Int(index)] != removed { sourceMap?[places[Int(index)]] = start }
            }
        }
        recorder.nameNodes(places, count: count)
        return places[Int(root)]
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
