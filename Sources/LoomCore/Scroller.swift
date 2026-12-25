import Foundation

public struct LoomScroller {
    public static let reach: CGFloat = 12
    public static let shortest: CGFloat = 24
    public static let squeezed: CGFloat = 8
    public static let width: CGFloat = 3
    public static let hoverWidth: CGFloat = 7
    public static let inset: CGFloat = 2
    public static let hold = 1.0
    public static let fade = 0.3

    private let start: CGFloat
    private let track: CGFloat
    private let visible: CGFloat
    private let content: CGFloat

    public init(start: CGFloat, track: CGFloat, visible: CGFloat, content: CGFloat) {
        self.start = start
        self.track = track
        self.visible = visible
        self.content = content
    }

    public var isNeeded: Bool { content > visible + 1 }

    private var end: CGFloat { content - visible }

    public static func strength(after age: Double) -> Double { strength(after: age, hold: hold, fade: fade) }

    public static func strength(after age: Double, hold: Double, fade: Double) -> Double {
        guard fade > 0 else { return age < hold ? 1 : 0 }
        return max(0, min(1, (hold + fade - age) / fade))
    }

    public func length(at offset: CGFloat) -> CGFloat {
        let full = min(track, max(Self.shortest, track * visible / content))
        let past = max(0, -offset, offset - end)
        return max(min(full, Self.squeezed), full - past)
    }

    public func position(at offset: CGFloat, length: CGFloat) -> CGFloat {
        start + (track - length) * min(1, max(0, offset / end))
    }

    public func offset(dragging point: CGFloat, grab: CGFloat, length: CGFloat) -> CGFloat {
        min(1, max(0, (point - start - length * grab) / max(1, track - length))) * end
    }
}

public enum LoomScrollerPress: Equatable {
    case holds(grab: CGFloat, moves: Bool)
    case pages(CGFloat)

    public init(at point: CGFloat, knob: CGFloat, length: CGFloat, jumps: Bool, page: CGFloat) {
        if point >= knob, point <= knob + length {
            self = .holds(grab: (point - knob) / length, moves: false)
        } else if jumps {
            self = .holds(grab: 0.5, moves: true)
        } else {
            self = .pages(point < knob ? -page : page)
        }
    }
}
