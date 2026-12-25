import Foundation

struct CursorChecks {
    static let interval = 0.05

    private var last: (point: CGPoint, time: Double)?

    mutating func isDue(at point: CGPoint, time: Double, drawsAgainSoon: Bool) -> Bool {
        if drawsAgainSoon, let last, last.point == point, time >= last.time, time - last.time < Self.interval { return false }
        last = (point, time)
        return true
    }
}
