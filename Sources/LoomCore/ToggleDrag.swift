import Foundation

public enum LoomToggleWrite: Equatable {
    case binding(Bool)
    case change(Bool)
    case tap
}

public struct LoomToggleDrag {
    public struct Session {
        public private(set) weak var element: Element?
        public var motion: LoomToggleDrag

        public init(element: Element, at start: CGPoint, shown: Bool, value: Bool) {
            self.element = element
            motion = LoomToggleDrag(at: start, shown: shown, value: value)
        }

        @discardableResult
        public mutating func move(to p: CGPoint, unit: CGFloat, mirrored: Bool = false) -> Bool {
            motion.move(to: p, unit: unit, mirrored: mirrored)
        }

        public func release(in pressed: Element, shown: Bool? = nil, value: Bool, isBusy: Bool, isAttached: (Element) -> Bool, isBelow: Bool) -> Release {
            guard let element else { return .ignore }
            return motion.release(toggle: element, in: pressed, shown: shown, value: value, isBusy: isBusy,
                                  isAttached: isAttached(pressed) && isAttached(element), isBelow: isBelow)
        }
    }

    public enum Release: Equatable {
        case click
        case ignore
        case turn(Bool)
    }

    public static let threshold: CGFloat = 3
    public static let travel: CGFloat = 14
    public static let stretch: CGFloat = 3

    public static func unit(_ size: CGSize) -> CGFloat { max(0, min(size.width / 44, size.height / 24)) }

    public static func write(to element: Element, side: Bool, allowsChange: Bool = true) -> LoomToggleWrite {
        guard element.kind == .toggle, !element.style.disabled else { return .tap }
        if element.style.binding != nil { return .binding(side) }
        if allowsChange, element.style.onChange != nil { return .change(side) }
        return .tap
    }

    private let start: CGPoint
    private let initial: Bool
    private let asked: Bool?
    public private(set) var isDragged = false
    public private(set) var side: Bool
    public private(set) var offset: CGFloat = 0

    public init(at start: CGPoint, shown: Bool, value: Bool) {
        self.start = start
        initial = shown
        asked = shown == value ? nil : shown
        side = shown
    }

    @discardableResult
    public mutating func move(to p: CGPoint, unit: CGFloat, mirrored: Bool = false) -> Bool {
        let dx = (p.x - start.x) * (mirrored ? -1 : 1)
        isDragged = isDragged || hypot(dx, p.y - start.y) >= Self.threshold
        guard isDragged else { return false }
        let travel = max(Self.travel * unit, 0.001)
        let position = (initial ? 1 : 0) + dx / travel
        side = position == 0.5 ? initial : position > 0.5
        let displacement = (position - (side ? 1 : 0)) * travel
        let limit = Self.stretch * unit
        offset = limit > 0 ? displacement / (abs(displacement) + limit) * limit : 0
        return true
    }

    public func turns(to shown: Bool, from value: Bool) -> Bool { shown != asked ?? value }

    public func release(toggle: Element, in pressed: Element, shown: Bool? = nil, value: Bool, isBusy: Bool, isAttached: Bool, isBelow: Bool) -> Release {
        guard isDragged else { return .click }
        let target = shown ?? side
        guard !pressed.style.tapOnPress,
              !(pressed.kind == .button && pressed.style.disabled),
              !isBusy,
              !(toggle === pressed && toggle.style.disabled),
              isAttached,
              isBelow,
              turns(to: target, from: value) else { return .ignore }
        return .turn(target)
    }
}
