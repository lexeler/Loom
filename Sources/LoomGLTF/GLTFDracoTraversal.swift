struct GLTFDracoSequence {
    var corners: [Int32] = []
    var entries: [Int32] = []
}

struct GLTFDracoTraversal {
    private let table: GLTFDracoCorners
    private var sequence: GLTFDracoSequence
    private var seenFaces: [Bool]
    private var degrees: [Int]

    static func sequence(over table: GLTFDracoCorners, byDegree: Bool) -> GLTFDracoSequence {
        var walk = GLTFDracoTraversal(table)
        for face in walk.seenFaces.indices where !walk.seenFaces[face] {
            if byDegree { walk.followDegrees(from: face * 3) } else { walk.followDepth(from: face * 3) }
        }
        return walk.sequence
    }

    private init(_ table: GLTFDracoCorners) {
        self.table = table
        sequence = GLTFDracoSequence(entries: Array(repeating: -1, count: table.first.count))
        sequence.corners.reserveCapacity(table.first.count)
        seenFaces = Array(repeating: false, count: table.vertices.count / 3)
        degrees = Array(repeating: 0, count: table.first.count)
    }

    private func isSeen(_ corner: Int) -> Bool { corner < 0 || seenFaces[Int(UInt32(truncatingIfNeeded: corner) / 3)] }

    @discardableResult
    private mutating func visit(_ corner: Int) -> Bool {
        let vertex = table.vertex(corner)
        guard sequence.entries[vertex] < 0 else { return false }
        sequence.entries[vertex] = Int32(sequence.corners.count)
        sequence.corners.append(Int32(corner))
        return true
    }

    private mutating func priority(of corner: Int) -> Int {
        let vertex = table.vertex(corner)
        guard sequence.entries[vertex] < 0 else { return 0 }
        degrees[vertex] += 1
        return degrees[vertex] > 1 ? 1 : 2
    }

    private mutating func followDepth(from start: Int) {
        visit(GLTFDracoCorners.next(start))
        visit(GLTFDracoCorners.previous(start))
        var stack = [start]
        while var corner = stack.popLast() {
            while !isSeen(corner) {
                seenFaces[corner / 3] = true
                let right = table.opposite(GLTFDracoCorners.next(corner))
                if visit(corner), !table.isOpen(table.vertex(corner)) {
                    corner = right
                    continue
                }
                let left = table.opposite(GLTFDracoCorners.previous(corner))
                if isSeen(right) {
                    corner = left
                } else {
                    if !isSeen(left) { stack.append(left) }
                    corner = right
                }
            }
        }
    }

    private mutating func followDegrees(from start: Int) {
        var stacks: [[Int]] = [[start], [], []]
        var best = 0
        visit(GLTFDracoCorners.next(start))
        visit(GLTFDracoCorners.previous(start))
        visit(start)
        func pop() -> Int? {
            for priority in best..<3 {
                if let corner = stacks[priority].popLast() {
                    best = priority
                    return corner
                }
            }
            return nil
        }
        while var corner = pop() {
            guard !isSeen(corner) else { continue }
            while true {
                seenFaces[corner / 3] = true
                visit(corner)
                let right = table.opposite(GLTFDracoCorners.next(corner)), left = table.opposite(GLTFDracoCorners.previous(corner))
                let rightIsSeen = isSeen(right)
                if !isSeen(left) {
                    let priority = priority(of: left)
                    if rightIsSeen, priority <= best {
                        corner = left
                        continue
                    }
                    stacks[priority].append(left)
                    best = min(best, priority)
                }
                guard !rightIsSeen else { break }
                let priority = priority(of: right)
                if priority <= best {
                    corner = right
                    continue
                }
                stacks[priority].append(right)
                best = min(best, priority)
                break
            }
        }
    }
}
