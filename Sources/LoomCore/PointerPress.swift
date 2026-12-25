import Foundation

public struct LoomPointerPress {
    public static let holdDelay = 0.35

    public let checksWindowHit: Bool
    public let activatesOnPress: Bool
    public private(set) var isHeld = false
    private var travel: LoomPressTravel

    public init(on element: Element, from start: CGPoint, checksWindowHit: Bool) {
        self.checksWindowHit = checksWindowHit
        activatesOnPress = element.style.tapOnPress
        travel = LoomPressTravel(from: start)
    }

    public static func holdDelay(of element: Element, otherwise delay: Double = holdDelay) -> Double? {
        element.style.onLongPress == nil || element.style.disabled ? nil : element.style.longPressDelay ?? delay
    }

    public var isDrag: Bool { travel.isDrag }

    public mutating func move(to point: CGPoint, threshold: CGFloat) {
        travel.move(to: point, threshold: threshold)
    }

    public func allowsHold(at point: CGPoint) -> Bool {
        travel.allowsLongPress(at: point)
    }

    public mutating func hold(_ element: Element, isBusy: Bool, isShown: Bool = true) -> Int32? {
        guard !isHeld, !isDrag, isShown, !isBusy, !element.style.disabled, let action = element.style.onLongPress else { return nil }
        isHeld = true
        return action
    }
}
