public struct LoomRetirement<Item> {
    private var removed: [Item] = []
    private var committed: [Item] = []
    private var frame = -Double.infinity
    private var turnedAt = -Double.infinity

    public init() {}

    public var isEmpty: Bool { removed.isEmpty && committed.isEmpty }

    public mutating func retire(_ item: Item) { removed.append(item) }

    public mutating func turn(to frame: Double, now: Double) -> [Item] {
        guard frame != self.frame else { return [] }
        self.frame = frame
        return turn(now: now)
    }

    public mutating func turnIfStalled(now: Double, patience: Double = 0.1) -> [Item] {
        guard !isEmpty, now - turnedAt > patience else { return [] }
        return turn(now: now)
    }

    public mutating func takeAll() -> [Item] {
        guard !isEmpty else { return [] }
        let items = committed + removed
        committed.removeAll()
        removed.removeAll()
        return items
    }

    private mutating func turn(now: Double) -> [Item] {
        turnedAt = now
        guard !isEmpty else { return [] }
        let outlived = committed
        committed = removed
        removed = []
        return outlived
    }
}
