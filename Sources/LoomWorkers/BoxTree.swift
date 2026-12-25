@usableFromInline package protocol BoundingBox {
    associatedtype Point: SIMD where Point.Scalar == Float
    var lower: Point { get }
    var upper: Point { get }
    var cost: Float { get }
    init(lower: Point, upper: Point)
    func overlaps(_ box: Self) -> Bool
    func contains(_ box: Self) -> Bool
    func union(_ box: Self) -> Self
}

@usableFromInline package struct BoxTreeNode<Box: BoundingBox> {
    @usableFromInline package var box: Box
    @usableFromInline package var parent: Int32
    @usableFromInline package var child1: Int32
    @usableFromInline package var child2: Int32
    @usableFromInline package var height: Int32
    @usableFromInline package var data: Int32
    @usableFromInline package var enlarged = false

    @inlinable init(_ box: Box, parent: Int32 = -1, child1: Int32 = -1, child2: Int32 = -1, height: Int32 = 0, data: Int32 = -1) {
        self.box = box
        self.parent = parent
        self.child1 = child1
        self.child2 = child2
        self.height = height
        self.data = data
    }

    @inlinable @inline(__always) var isLeaf: Bool { child1 == -1 }

    @inlinable mutating func fit(_ first: Self, _ second: Self) {
        box = first.box.union(second.box)
        height = 1 + max(first.height, second.height)
    }

    @inlinable mutating func replaceChild(_ old: Int32, _ new: Int32) {
        if child1 == old { child1 = new } else { child2 = new }
    }
}

@usableFromInline package struct BoxTree<Box: BoundingBox> {
    @usableFromInline package var nodes: ContiguousArray<BoxTreeNode<Box>> = []
    @usableFromInline package var root: Int32 = -1
    @usableFromInline var freeList: Int32 = -1
    @usableFromInline var stack: ContiguousArray<Int32> = []
    @usableFromInline var units: ContiguousArray<(node: Int32, center: Box.Point)> = []
    @usableFromInline package var leafCount = 0

    @inlinable package init() {}

    @inlinable package var bytes: Int {
        nodes.capacity * MemoryLayout<BoxTreeNode<Box>>.stride + stack.capacity * MemoryLayout<Int32>.stride
            + units.capacity * MemoryLayout<(node: Int32, center: Box.Point)>.stride
    }

    @inlinable subscript(_ i: Int32) -> BoxTreeNode<Box> {
        @inline(__always) get { nodes[Int(i)] }
        @inline(__always) _modify { yield &nodes[Int(i)] }
    }

    @inlinable mutating func allocate() -> Int32 {
        if freeList != -1 {
            let i = freeList
            freeList = self[i].parent
            return i
        }
        nodes.append(BoxTreeNode(Box(lower: .zero, upper: .zero)))
        return Int32(nodes.count - 1)
    }

    @inlinable mutating func release(_ i: Int32) {
        self[i] = BoxTreeNode(Box(lower: .zero, upper: .zero), parent: freeList, height: -1)
        freeList = i
    }

    @inlinable package mutating func insert(_ box: Box, data: Int32) -> Int32 {
        let leaf = allocate()
        insertLeaf(leaf, box, data)
        leafCount += 1
        return leaf
    }

    @inlinable package mutating func remove(_ leaf: Int32) {
        removeLeaf(leaf)
        release(leaf)
        leafCount -= 1
    }

    @inlinable package mutating func move(_ leaf: Int32, _ box: Box) {
        removeLeaf(leaf)
        insertLeaf(leaf, box, self[leaf].data)
    }

    @inlinable package mutating func enlarge(_ leaf: Int32, _ box: Box) {
        self[leaf].box = box
        var p = self[leaf].parent
        while p != -1 {
            var node = self[p]
            if !node.box.contains(box) { node.box = node.box.union(box) } else if node.enlarged { break }
            node.enlarged = true
            self[p] = node
            p = node.parent
        }
    }

    @inlinable package mutating func rebuild() {
        guard root != -1, self[root].enlarged else { return }
        units.removeAll(keepingCapacity: true)
        var i = root
        while true {
            let node = self[i]
            if !node.isLeaf && node.enlarged {
                stack.append(node.child1)
                release(i)
                i = node.child2
                continue
            }
            units.append((i, node.box.lower + node.box.upper))
            guard let waiting = stack.popLast() else { break }
            i = waiting
        }
        root = build(0, units.count, -1)
    }

    @inlinable mutating func build(_ lo: Int, _ hi: Int, _ parent: Int32) -> Int32 {
        let first = units[lo]
        if hi - lo == 1 {
            self[first.node].parent = parent
            return first.node
        }
        var lower = first.center, upper = lower
        for k in (lo + 1)..<hi {
            let center = units[k].center
            lower.replace(with: center, where: center .< lower)
            upper.replace(with: center, where: center .> upper)
        }
        let d = upper - lower
        var axis = 0
        for other in 1..<Box.Point.scalarCount where !(d[axis] >= d[other]) { axis = other }
        let split = (lower[axis] + upper[axis]) * 0.5
        var i = lo, j = hi - 1
        units[lo] = first
        while i <= j {
            if units[i].center[axis] < split {
                i += 1
            } else {
                units.swapAt(i, j)
                j -= 1
            }
        }
        let n = hi - lo
        let least = max(1, n / 8)
        let mid = (i - lo < least || hi - i < least) ? lo + n / 2 : i
        let index = allocate()
        let c1 = build(lo, mid, index)
        let c2 = build(mid, hi, index)
        var node = BoxTreeNode(Box(lower: lower, upper: upper), parent: parent, child1: c1, child2: c2)
        node.fit(self[c1], self[c2])
        self[index] = node
        return index
    }

    @inlinable mutating func insertLeaf(_ leaf: Int32, _ box: Box, _ data: Int32) {
        guard root != -1 else {
            root = leaf
            self[leaf] = BoxTreeNode(box, data: data)
            return
        }
        var index = root, child1 = self[root].child1, child2 = self[root].child2
        var area = self[root].box.cost, combined = self[root].box.union(box).cost
        while child1 != -1 {
            let first = self[child1], second = self[child2]
            let area1 = first.box.cost, area2 = second.box.cost
            let combined1 = box.union(first.box).cost, combined2 = box.union(second.box).cost
            let cost = 2 * combined
            let inheritance = 2 * (combined - area)
            let cost1 = (first.isLeaf ? combined1 : combined1 - area1) + inheritance
            let cost2 = (second.isLeaf ? combined2 : combined2 - area2) + inheritance
            if cost < cost1 && cost < cost2 { break }
            let goesFirst = cost1 < cost2
            index = goesFirst ? child1 : child2
            area = goesFirst ? area1 : area2
            combined = goesFirst ? combined1 : combined2
            child1 = goesFirst ? first.child1 : second.child1
            child2 = goesFirst ? first.child2 : second.child2
        }
        let node = self[index]
        let parent = allocate()
        self[parent] = BoxTreeNode(box.union(node.box), parent: node.parent, child1: index, child2: leaf, height: node.height + 1)
        replaceChild(node.parent, index, parent)
        self[index].parent = parent
        self[leaf] = BoxTreeNode(box, parent: parent, data: data)
        refit(parent)
    }

    @inlinable mutating func removeLeaf(_ leaf: Int32) {
        if leaf == root {
            root = -1
            return
        }
        let parent = self[leaf].parent, node = self[parent]
        let sibling = node.child1 == leaf ? node.child2 : node.child1
        replaceChild(node.parent, parent, sibling)
        self[sibling].parent = node.parent
        release(parent)
        refit(node.parent)
    }

    @inlinable mutating func replaceChild(_ parent: Int32, _ old: Int32, _ new: Int32) {
        if parent == -1 { root = new } else { self[parent].replaceChild(old, new) }
    }

    @inlinable mutating func refit(_ start: Int32) {
        var uneven = fitUntilUneven(start)
        while uneven != -1 { uneven = fitUntilUneven(rotate(uneven)) }
    }

    @inlinable mutating func fitUntilUneven(_ start: Int32) -> Int32 {
        var index = start
        while index != -1 {
            let node = self[index]
            let first = self[node.child1], second = self[node.child2]
            if node.height >= 2 && abs(second.height - first.height) > 1 { break }
            self[index].fit(first, second)
            index = node.parent
        }
        return index
    }

    @inlinable mutating func rotate(_ index: Int32) -> Int32 {
        let old = self[index], first = self[old.child1], second = self[old.child2]
        let secondRises = second.height > first.height
        let raised = secondRises ? old.child2 : old.child1, stays = secondRises ? first : second
        var node = old, top = secondRises ? second : first
        let firstIsTaller = self[top.child1].height > self[top.child2].height
        let high = firstIsTaller ? top.child1 : top.child2, low = firstIsTaller ? top.child2 : top.child1
        node.replaceChild(raised, low)
        node.parent = raised
        node.fit(stays, self[low])
        top.child1 = index
        top.child2 = high
        top.parent = old.parent
        top.fit(node, self[high])
        self[index] = node
        self[raised] = top
        self[low].parent = index
        replaceChild(old.parent, index, raised)
        return old.parent
    }

    @inlinable @inline(__always) func following(_ node: Int32, under start: Int32) -> Int32 {
        var i = node, parent = start
        while parent != -1 {
            let above = self[parent]
            if above.child2 == i { return above.child1 }
            i = parent
            parent = above.parent
        }
        return -1
    }

    @inlinable @inline(__always) package func next(_ i: inout Int32, where crosses: (Box) -> Bool) -> Int32? {
        while i != -1 {
            let node = self[i]
            if !crosses(node.box) {
                i = following(i, under: node.parent)
            } else if node.isLeaf {
                i = following(i, under: node.parent)
                return node.data
            } else {
                i = node.child2
            }
        }
        return nil
    }

    @inlinable @inline(__always) package func visit(_ box: Box, _ body: (Int32) -> Void) {
        var i = root
        while let item = next(&i, where: { $0.overlaps(box) }) { body(item) }
    }
}
