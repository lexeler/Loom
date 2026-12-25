import Foundation

enum ReorderLiftMath {
    static func displacement(from position: CGPoint, to target: CGPoint) -> CGPoint {
        CGPoint(x: position.x - target.x, y: position.y - target.y)
    }

    static func shiftedOrigin(_ origin: CGPoint, by offset: CGPoint) -> CGPoint {
        CGPoint(x: origin.x - offset.x, y: origin.y - offset.y)
    }

    static func unionSlotRect(_ frames: [CGRect]) -> CGRect? {
        var result: CGRect?
        for frame in frames {
            result = result.map { $0.union(frame) } ?? frame
        }
        return result
    }
}
