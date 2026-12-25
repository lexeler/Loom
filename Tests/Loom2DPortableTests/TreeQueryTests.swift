import XCTest
@testable import Loom2D

final class TreeQueryTests: XCTestCase {
    private var seed: UInt64 = 21

    private func range(_ low: Float, _ high: Float) -> Float {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return low + (high - low) * Float(seed >> 40) / Float(1 << 24)
    }

    private func box() -> P2AABB {
        let center = V2(range(-12, 12), range(-12, 12)), half = V2(range(0.1, 2), range(0.1, 2))
        return P2AABB(lower: center - half, upper: center + half)
    }

    private func secondChildFirst(_ tree: P2Tree, _ area: P2AABB) -> [Int32] {
        var found: [Int32] = [], waiting = tree.root == -1 ? [] : [tree.root]
        while let i = waiting.popLast() {
            let node = tree.nodes[Int(i)]
            guard node.box.overlaps(area) else { continue }
            if node.child1 == -1 { found.append(node.data) } else { waiting += [node.child1, node.child2] }
        }
        return found
    }

    func testBoxesAndRaysVisitTheSameLeavesInTheSameOrderWhileTheTreeChanges() {
        var tree = P2Tree(), found = P2Buffer<Int32>()
        defer { found.free() }
        var leaves: [Int32: Int32] = [:], boxes: [Int32: P2AABB] = [:]
        for round in 0..<400 {
            let item = Int32(range(0, 60))
            if let leaf = leaves[item] {
                switch round % 3 {
                case 0:
                    tree.remove(leaf)
                    leaves[item] = nil
                    boxes[item] = nil
                case 1:
                    boxes[item] = box()
                    tree.move(leaf, boxes[item]!)
                default:
                    boxes[item] = boxes[item]!.union(box())
                    tree.enlarge(leaf, boxes[item]!)
                    if round % 2 == 0 { tree.rebuild() }
                }
            } else {
                boxes[item] = box()
                leaves[item] = tree.insert(boxes[item]!, data: item)
            }
            let area = box().inflated(2)
            var visited: [Int32] = []
            tree.visit(area) { visited.append($0) }
            XCTAssertEqual(visited, secondChildFirst(tree, area))
            XCTAssertEqual(visited.sorted(), boxes.filter { $0.value.overlaps(area) }.map(\.key).sorted())
            found.removeAll()
            tree.query(area, into: &found)
            XCTAssertEqual((0..<found.count).map { found[$0] }, visited)

            let start = V2(range(-14, 14), range(-14, 14)), end = V2(range(-14, 14), range(-14, 14))
            var crossed: Set<Int32> = []
            tree.rayCast(from: start, to: end, maxFraction: 1) { item, _ in
                XCTAssertTrue(crossed.insert(item).inserted)
                return -1
            }
            for (item, box) in boxes {
                let a = (box.lower - start) / (end - start), b = (box.upper - start) / (end - start)
                let enter = max(min(a.x, b.x), min(a.y, b.y), 0), exit = min(max(a.x, b.x), max(a.y, b.y), 1)
                if enter + 1e-3 < exit { XCTAssertTrue(crossed.contains(item), "\(item) in round \(round)") }
                if enter > exit + 1e-3 { XCTAssertFalse(crossed.contains(item), "\(item) in round \(round)") }
            }
        }
        for leaf in leaves.values { tree.remove(leaf) }
        XCTAssertEqual(tree.root, -1)
    }
}
