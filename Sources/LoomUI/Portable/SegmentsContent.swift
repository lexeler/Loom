import Foundation
import LoomCore

struct LoomSegmentsContent<Ink: Equatable> {
    var titles: [String] = []
    var icons: [[String]] = []
    var compact = false
    var compactStyle: LoomCompactSegmentStyle?
    var ink: Ink?
    var inactiveInk: Ink?

    static func icons(_ names: [[String]]) -> [[String]] {
        names.contains { !$0.isEmpty } ? names : []
    }

    mutating func update(to next: Self) -> Bool {
        defer { self = next }
        return titles != next.titles || icons != next.icons || compact != next.compact || compactStyle != next.compactStyle
            || inactiveInk != next.inactiveInk || ink != next.ink
    }
}

struct LoomSegmentIconLoad {
    private(set) var scale: CGFloat = 0
    private(set) var generation = 0

    mutating func begin(scale: CGFloat) -> Int? {
        guard self.scale != scale else { return nil }
        cancel()
        self.scale = scale
        return generation
    }

    mutating func cancel() {
        generation += 1
    }
}
