import Foundation

public struct ReorderDrag {
    public enum Phase {
        case waiting
        case dragging
        case landing
    }

    static let gridSlop: CGFloat = 4
    static let holdSlop: CGFloat = 2

    public let from: Int
    let range: ClosedRange<Int>
    let rowTop: CGFloat
    let rowBottom: CGFloat
    public let horizontal: Bool
    public let grid: Bool
    let lazy: Bool
    public let hold: Bool
    public private(set) var phase = Phase.waiting
    public private(set) var hole: Int
    private(set) var down: CGPoint
    private(set) var pointer: CGPoint
    public private(set) var origin: CGPoint = .zero
    private var followed = false

    init(from: Int, range: ClosedRange<Int>, down: CGPoint, row: CGRect, horizontal: Bool, hold: Bool, grid: Bool, lazy: Bool) {
        self.from = from
        self.range = range
        self.horizontal = horizontal
        self.hold = hold
        self.grid = grid
        self.lazy = lazy
        rowTop = horizontal ? row.minX : row.minY
        rowBottom = horizontal ? row.maxX : row.maxY
        hole = from
        pointer = down
        self.down = down
    }

    public var isActive: Bool { phase != .waiting }
    public var isLanding: Bool { phase == .landing }
    public var hasMoved: Bool { hole != from }

    public mutating func startsLift(at point: CGPoint) -> Bool {
        if hold {
            pointer = point
            return false
        }
        if grid { return hypot(point.x - down.x, point.y - down.y) > Self.gridSlop }
        let main = horizontal ? point.x : point.y
        return main < rowTop || main >= rowBottom
    }

    public mutating func finishHold() -> Bool {
        guard abs(pointer.x - down.x) <= Self.holdSlop, abs(pointer.y - down.y) <= Self.holdSlop else { return false }
        down = pointer
        return true
    }

    mutating func lift(at origin: CGPoint) {
        self.origin = origin
        phase = .dragging
    }

    mutating func land() { phase = .landing }

    mutating func moveHole(to index: Int) { hole = index }

    public func position(at point: CGPoint, from current: CGPoint, contentStart: CGFloat?) -> CGPoint {
        if grid { return CGPoint(x: (origin.x + point.x - down.x).rounded(), y: (origin.y + point.y - down.y).rounded()) }
        if horizontal { return CGPoint(x: max(contentStart ?? -.infinity, (rowTop + point.x - down.x).rounded()), y: current.y) }
        return CGPoint(x: current.x, y: max(contentStart ?? 0, (rowTop + point.y - down.y).rounded()))
    }

    public mutating func springsToPointer() -> Bool {
        defer { followed = true }
        return !followed && !grid && !(horizontal && hold)
    }

    public func autoscroll(at point: CGPoint, in frame: CGRect) -> CGFloat {
        let (main, start, end) = horizontal ? (point.x, frame.minX, frame.maxX) : (point.y, frame.minY, frame.maxY)
        return main < start ? main - start : max(0, main - end)
    }

    func destination(_ index: Int, isMovable: (Int) -> Bool) -> Int {
        let target = min(max(index, range.lowerBound), range.upperBound)
        guard lazy else { return target }
        let step = target < hole ? -1 : 1
        var reached = hole
        while reached != target, isMovable(reached + step) { reached += step }
        return reached
    }
}

public enum LoomAutoscroll {
    public static let interval = 0.05
    static let longestStep: CGFloat = 24

    public static func step(past distance: CGFloat) -> CGFloat { min(longestStep, max(-longestStep, distance)) }
}

public enum ReorderMove: CaseIterable {
    case back
    case forward

    var offset: Int { self == .back ? -1 : 1 }

    func title(horizontal: Bool) -> LoomAppText {
        switch (self, horizontal) {
        case (.back, true): LoomAppText("VoiceOver.Common.MoveEarlier", "Move Earlier")
        case (.back, false): LoomAppText("VoiceOver.Common.MoveUp", "Move Up")
        case (.forward, true): LoomAppText("VoiceOver.Common.MoveLater", "Move Later")
        case (.forward, false): LoomAppText("VoiceOver.Common.MoveDown", "Move Down")
        }
    }

    public struct Action {
        public let name: String
        public let offset: Int
    }

    public static func actions(from index: Int, in range: ClosedRange<Int>, horizontal: Bool, localize: (String) -> String?) -> [Action] {
        available(from: index, in: range).map { Action(name: $0.title(horizontal: horizontal).text(localize), offset: $0.offset) }
    }

    static func available(from index: Int, in range: ClosedRange<Int>) -> [ReorderMove] {
        allCases.filter { destination(from: index, by: $0.offset, in: range) != nil }
    }

    public static func destination(from index: Int, by offset: Int, in range: ClosedRange<Int>) -> Int? {
        let target = index + offset
        return range.contains(target) ? target : nil
    }
}
