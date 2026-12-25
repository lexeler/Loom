import Foundation
import LoomGeometry

package enum LoomFollowAxis: String {
    case x, y

    package var keyPath: String { "position." + rawValue }
    package var suffix: String { "." + rawValue }

    package func value(of point: CGPoint) -> CGFloat { self == .x ? point.x : point.y }
}

package enum LoomFollowRule {
    package static func follows(repeats: Float, stays: Bool, own: Bool) -> Bool { own || (repeats <= 1 && !stays) }
}

package struct LoomFollowGeometry: Equatable {
    package let scaleX: CGFloat
    package let scaleY: CGFloat
    package let pivot: CGPoint

    package init(scaleX: CGFloat, scaleY: CGFloat, pivot: CGPoint) {
        self.scaleX = scaleX
        self.scaleY = scaleY
        self.pivot = pivot
    }

    package init(origin: CGPoint, unitX: CGPoint, unitY: CGPoint, source: CGPoint, follower: CGPoint) {
        self.init(scaleX: unitX.x - origin.x, scaleY: unitY.y - origin.y, pivot: CGPoint(x: source.x - follower.x, y: source.y - follower.y))
    }

    package func offset(_ value: CGFloat, from rest: CGFloat, along axis: LoomFollowAxis) -> Double {
        Double((value - rest) * (axis == .x ? scaleX : scaleY))
    }

    package func relative(_ transform: LoomTransform3D) -> LoomTransform3D {
        var moved = transform
        moved.m41 *= scaleX
        moved.m42 *= scaleY
        return moved.anchored(at: .zero, in: CGRect(origin: pivot, size: .zero))
    }

    package func scaled(x: CGFloat, y: CGFloat) -> LoomTransform3D {
        relative(LoomTransform3D(affine: LoomTransform(scaleX: x, y: y)))
    }

    package func scaled(to value: Double, from rest: Double, x: Bool, y: Bool) -> LoomTransform3D {
        let share = CGFloat(value) / (rest == 0 ? 1 : CGFloat(rest))
        return scaled(x: x ? share : 1, y: y ? share : 1)
    }

    package func turned(by angle: Double) -> LoomTransform3D {
        let mirrored = scaleX * scaleY < 0
        return relative(LoomTransform3D(affine: LoomTransform(rotationAngle: CGFloat(angle) * (mirrored ? -1 : 1))))
    }
}

package struct LoomFollowedMove: Equatable {
    package private(set) var offset = CGPoint.zero

    package init() {}

    package mutating func add(position from: CGPoint, to: CGPoint) {
        offset.x += from.x - to.x
        offset.y += from.y - to.y
    }

    package mutating func add(bounds from: CGRect, to: CGRect, anchor: CGPoint, aboutCenter: Bool = false) {
        let share = aboutCenter ? CGPoint(x: anchor.x - 0.5, y: anchor.y - 0.5) : anchor
        offset.x -= (from.width - to.width) * share.x + (from.minX - to.minX)
        offset.y -= (from.height - to.height) * share.y + (from.minY - to.minY)
    }

    package func startOffsets(in geometry: LoomFollowGeometry) -> [(axis: LoomFollowAxis, offset: Double)] {
        let offsets: [(axis: LoomFollowAxis, offset: Double)] = [(.x, geometry.offset(offset.x, from: 0, along: .x)), (.y, geometry.offset(offset.y, from: 0, along: .y))]
        return offsets.filter { abs($0.offset) >= 0.01 }
    }
}

package struct LoomFollowedTurn: Equatable {
    package typealias Controls = (x1: Double, y1: Double, x2: Double, y2: Double)

    package private(set) var angles: [Double]
    package private(set) var times: [Double]

    package init?(_ stops: [Double], times keyTimes: [Double]?, from rest: Double, curves: [Controls]) {
        let count = stops.count
        guard count >= 2 else { return nil }
        let keys = keyTimes.flatMap { $0.count == count ? $0 : nil } ?? (0..<count).map { Double($0) / Double(count - 1) }
        angles = [stops[0] - rest]
        times = [keys[0]]
        for i in 0..<(count - 1) {
            let curve: Controls = curves.isEmpty ? (0, 0, 1, 1) : curves[min(i, curves.count - 1)]
            let linear = curve == (0, 0, 1, 1)
            let turn = stops[i + 1] - stops[i], span = keys[i + 1] - keys[i]
            let steps = LoomFollowedTurn.steps(turn, linear: linear)
            for step in 1...steps {
                let share = Double(step) / Double(steps)
                let eased = linear ? share : LoomAnimationTiming.bezier(curve.x1, curve.y1, curve.x2, curve.y2, share)
                angles.append(stops[i] + turn * eased - rest)
                times.append(keys[i] + span * share)
            }
        }
    }

    private static func steps(_ turn: Double, linear: Bool) -> Int {
        turn == 0 ? 1 : min(48, max(linear ? 2 : 8, Int((abs(turn) / (.pi / 48)).rounded(.up))))
    }
}

extension LoomTransform3D {
    package var onlyMoves: Bool { onlyScalesAndMoves && m11 == 1 && m22 == 1 }

    package var onlyScalesAndMoves: Bool {
        m12 == 0 && m13 == 0 && m14 == 0 && m21 == 0 && m23 == 0 && m24 == 0 && m31 == 0 && m32 == 0 && m33 == 1 && m34 == 0 && m43 == 0 && m44 == 1
    }

    package func countermove(flipped: Bool) -> LoomTransform3D? {
        guard onlyMoves else { return nil }
        var counter = self
        counter.m41 = -m41
        counter.m42 *= flipped ? 1 : -1
        return counter
    }
}
