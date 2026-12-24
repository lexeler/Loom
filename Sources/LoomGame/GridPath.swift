import Foundation

struct LoomPathHeap {
    private struct Entry {
        let node: Int32
        let priority: UInt64

        init(node: Int32, score: Float, cost: Float) {
            self.node = node
            priority = UInt64(score.bitPattern) << 32 | UInt64(~cost.bitPattern)
        }

        var cost: Float { Float(bitPattern: ~UInt32(truncatingIfNeeded: priority)) }

        @inline(__always) func precedes(_ other: Entry) -> Bool {
            priority < other.priority || priority == other.priority && node < other.node
        }
    }

    private var entries: [Entry] = []
    private var firstIsTaken = false

    var capacity: Int { entries.capacity }
    var isEmpty: Bool { entries.count == (firstIsTaken ? 1 : 0) }

    mutating func reserve(_ needed: Int) { entries.reserveCapacity(needed) }

    @inline(__always) mutating func removeAll() {
        entries.removeAll(keepingCapacity: true)
        firstIsTaken = false
    }

    @inline(__always) mutating func push(node: Int32, score: Float, cost: Float) {
        let item = Entry(node: node, score: score, cost: cost)
        if firstIsTaken {
            firstIsTaken = false
            replaceFirst(item)
            return
        }
        var index = entries.count
        entries.append(item)
        while index > 0 {
            let parent = (index - 1) >> 1
            let prior = entries[parent]
            if !item.precedes(prior) { break }
            entries[index] = prior
            index = parent
        }
        entries[index] = item
    }

    @inline(__always) mutating func pop() -> (node: Int32, cost: Float) {
        if firstIsTaken { replaceFirst(entries.removeLast()) }
        firstIsTaken = true
        return (entries[0].node, entries[0].cost)
    }

    @inline(never) private mutating func replaceFirst(_ item: Entry) {
        var index = 0
        while true {
            var child = index << 1 + 2
            if child < entries.count {
                let left = entries[child - 1], right = entries[child]
                if left.priority == right.priority {
                    child -= left.node < right.node ? 1 : 0
                } else {
                    child -= left.priority < right.priority ? 1 : 0
                }
            } else {
                child -= 1
            }
            guard child < entries.count, entries[child].precedes(item) else { break }
            entries[index] = entries[child]
            index = child
        }
        entries[index] = item
    }
}

public final class LoomGridPathfinder {
    public static let maxCells = 1 << 20
    public static let blockedValue: UInt8 = 255

    public private(set) var lastExpanded: Int = 0

    private struct Cell {
        var cost: Float = 0
        var parent: Int32 = -1
        var generation: Int32 = 0
    }

    private var records: [Cell] = []
    private var generation: Int32 = 0
    private var heap = LoomPathHeap()

    public init() {}

    var scratchCapacities: [Int] { [records.count, heap.capacity] }

    private func nextGeneration(_ count: Int) -> Int32 {
        if count > records.count || generation == .max {
            records = Array(repeating: Cell(), count: max(count, records.count))
            generation = 0
            heap.reserve(min(count * 2, 1 << 16))
        }
        generation += 1
        return generation
    }

    static func validGrid(width: Int, height: Int, count: Int) -> Bool {
        guard width > 0, height > 0, width <= maxCells, height <= maxCells else { return false }
        let cells = width * height
        return cells <= maxCells && count == cells
    }

    public func findPath(width: Int, height: Int, blocked: [UInt8], from: SIMD2<Int32>, to: SIMD2<Int32>, diagonal: Bool = true, smooth: Bool = false, maxExpanded: Int = 1 << 20, into path: inout [SIMD2<Int32>]) -> Bool {
        let cells = blocked
        path.removeAll(keepingCapacity: true)
        lastExpanded = 0
        guard Self.validGrid(width: width, height: height, count: blocked.count) else { return false }
        let startX = Int(from.x), startY = Int(from.y), goalX = Int(to.x), goalY = Int(to.y)
        guard startX >= 0, startX < width, startY >= 0, startY < height else { return false }
        guard goalX >= 0, goalX < width, goalY >= 0, goalY < height else { return false }
        let start = startY * width + startX
        let goal = goalY * width + goalX
        guard cells[start] != Self.blockedValue, cells[goal] != Self.blockedValue else { return false }
        if start == goal {
            path.append(from)
            return true
        }

        let cellCount = width * height
        let stamp = nextGeneration(cellCount)
        return Self.search(width: width, height: height, cells: cells, from: from, start: start, goal: goal,
                           diagonal: diagonal, smooth: smooth, maxExpanded: maxExpanded, stamp: stamp,
                           records: &records, queue: &heap, expanded: &lastExpanded, into: &path)
    }

    private static func search(width: Int, height: Int, cells: [UInt8], from: SIMD2<Int32>, start: Int, goal: Int,
                               diagonal: Bool, smooth: Bool, maxExpanded: Int, stamp: Int32,
                               records: inout [Cell], queue: inout LoomPathHeap, expanded: inout Int, into path: inout [SIMD2<Int32>]) -> Bool {
        let cellCount = cells.count
        let startX = Int(from.x), startY = Int(from.y)
        let goalX = goal % width, goalY = goal / width
        queue.removeAll()

        let diagonalStep: Float = 1.4142135
        let diagonalExtra: Float = diagonalStep - 1
        let limit = max(0, maxExpanded)

        @inline(__always) func heuristic(_ x: Int, _ y: Int) -> Float {
            let dx = abs(x - goalX), dy = abs(y - goalY)
            if diagonal {
                return Float(max(dx, dy)) + diagonalExtra * Float(min(dx, dy))
            }
            return Float(dx + dy)
        }

        records[start] = Cell(generation: stamp)
        queue.push(node: Int32(start), score: heuristic(startX, startY), cost: 0)
        var found = false

        while !queue.isEmpty {
            let (node, nodeCost) = queue.pop()
            let current = Int(node)
            if records[current].generation == -stamp || nodeCost > records[current].cost { continue }
            records[current].generation = -stamp
            expanded += 1
            if expanded > limit { break }
            if current == goal {
                found = true
                break
            }
            let y = current / width
            let x = current - y * width
            @inline(__always) func visit(_ next: Int, _ nx: Int, _ ny: Int, _ step: Float) {
                let value = cells[next]
                if value == Self.blockedValue || records[next].generation == -stamp { return }
                let nextCost = nodeCost + step * (1 + Float(value) * 0.0625)
                if records[next].generation != stamp || nextCost < records[next].cost {
                    records[next] = Cell(cost: nextCost, parent: node, generation: stamp)
                    queue.push(node: Int32(next), score: nextCost + heuristic(nx, ny), cost: nextCost)
                }
            }
            let right = x + 1 < width && cells[current + 1] != blockedValue
            let left = x > 0 && cells[current - 1] != blockedValue
            let down = y + 1 < height && cells[current + width] != blockedValue
            let up = y > 0 && cells[current - width] != blockedValue
            if right { visit(current + 1, x + 1, y, 1) }
            if left { visit(current - 1, x - 1, y, 1) }
            if down { visit(current + width, x, y + 1, 1) }
            if up { visit(current - width, x, y - 1, 1) }
            if diagonal {
                if right && down { visit(current + width + 1, x + 1, y + 1, diagonalStep) }
                if left && down { visit(current + width - 1, x - 1, y + 1, diagonalStep) }
                if right && up { visit(current - width + 1, x + 1, y - 1, diagonalStep) }
                if left && up { visit(current - width - 1, x - 1, y - 1, diagonalStep) }
            }
        }
        guard found else { return false }

        var current = goal
        var steps = 0
        while current >= 0 && current < cellCount && steps < cellCount {
            let y = current / width
            path.append(SIMD2<Int32>(Int32(current - y * width), Int32(y)))
            current = Int(records[current].parent)
            steps += 1
        }
        guard path.last == from else {
            path.removeAll(keepingCapacity: true)
            return false
        }
        path.reverse()

        if smooth && path.count > 2 {
            var write = 1
            var anchor = path[0]
            var index = 1
            let last = path.count - 1
            var straight = true
            func cost(_ point: SIMD2<Int32>) -> UInt8 { cells[Int(point.y) * width + Int(point.x)] }
            var worst = max(cost(anchor), cost(path[1]))
            while index < last {
                worst = max(worst, cost(path[index + 1]))
                if straight {
                    straight = path[index + 1] &- path[index] == path[index] &- path[index - 1]
                }
                if !straight && !Self.lineIsClear(cells: cells, width: width, height: height, from: anchor, to: path[index + 1], blockingAt: worst + 1) {
                    path[write] = path[index]
                    anchor = path[index]
                    worst = max(cost(anchor), cost(path[index + 1]))
                    straight = true
                    write += 1
                }
                index += 1
            }
            path[write] = path[last]
            write += 1
            path.removeLast(path.count - write)
        }
        return true
    }

    static func lineIsClear(cells: [UInt8], width: Int, height: Int, from: SIMD2<Int32>, to: SIMD2<Int32>, blockingAt threshold: UInt8 = blockedValue) -> Bool {
        var x = Int(from.x), y = Int(from.y)
        let endX = Int(to.x), endY = Int(to.y)
        @inline(__always) func walkable(_ cx: Int, _ cy: Int) -> Bool {
            cx >= 0 && cx < width && cy >= 0 && cy < height && cells[cy * width + cx] < threshold
        }
        guard (0..<width).contains(endX), (0..<height).contains(endY), walkable(x, y) else { return false }
        if y == endY {
            let first = y * width + min(x, endX)
            return !cells[first...(first + abs(endX - x))].contains { $0 >= threshold }
        }
        if x == endX {
            let first = min(y, endY) * width + x
            let last = max(y, endY) * width + x
            for index in stride(from: first, through: last, by: width) {
                if cells[index] >= threshold { return false }
            }
            return true
        }
        let dx = abs(endX - x), dy = abs(endY - y)
        let stepX = endX > x ? 1 : -1, stepY = endY > y ? 1 : -1
        var ix = 0, iy = 0
        while ix < dx || iy < dy {
            let decision = (1 + 2 * ix) * dy - (1 + 2 * iy) * dx
            if decision == 0 {
                if !walkable(x + stepX, y) || !walkable(x, y + stepY) { return false }
                x += stepX
                y += stepY
                ix += 1
                iy += 1
            } else if decision < 0 {
                x += stepX
                ix += 1
            } else {
                y += stepY
                iy += 1
            }
            if !walkable(x, y) { return false }
        }
        return true
    }

    public static func lineIsClear(width: Int, height: Int, blocked: [UInt8], from: SIMD2<Int32>, to: SIMD2<Int32>) -> Bool {
        guard validGrid(width: width, height: height, count: blocked.count) else { return false }
        return lineIsClear(cells: blocked, width: width, height: height, from: from, to: to)
    }
}
