package enum LoomOpacityFollow {
    package static func next(_ value: Float, shown: @autoclosure () -> Float, held: inout Float?) -> Float? {
        guard value != 1 || held != nil else { return nil }
        held = value == 1 ? nil : value
        return shown() == value ? nil : value
    }
}

package struct LoomFollowedLevels {
    package private(set) var still: Float = 1
    private var moving: Float?

    package init() {}

    package var rest: Float { still * (moving ?? 1) }

    @discardableResult
    package mutating func add(_ level: Float, moves: @autoclosure () -> Bool = false) -> Bool {
        guard moving == nil, moves() else {
            still *= level
            return false
        }
        moving = level
        return true
    }
}
