import Foundation
import LoomCore
import LoomGeometry

package struct LoomClipLag {
    private let offset: CGPoint
    private let growth: CGSize

    package init(from left: CGRect, to rect: CGRect) {
        offset = CGPoint(x: left.minX - rect.minX, y: left.minY - rect.minY)
        growth = CGSize(width: left.width - rect.width, height: left.height - rect.height)
    }

    package func shown(_ rect: CGRect, _ part: CGFloat) -> CGRect {
        CGRect(x: rect.minX + offset.x * part, y: rect.minY + offset.y * part, width: max(0, rect.width + growth.width * part), height: max(0, rect.height + growth.height * part))
    }
}

public struct LoomRoundedClip: Equatable {
    public var rect: CGRect
    public var corners: LoomCornerGeometry
    public let isContinuous: Bool

    private static let continuousReach: CGFloat = 1.53

    public init(_ rect: CGRect, corners: LoomCornerGeometry, isContinuous: Bool = false) {
        (self.rect, self.corners, self.isContinuous) = (rect, corners, isContinuous)
    }

    public func cuts(_ frame: CGRect) -> Bool {
        let shown = frame.intersection(rect)
        guard !shown.isNull else { return false }
        let left = shown.minX - rect.minX, right = rect.maxX - shown.maxX, top = shown.minY - rect.minY, bottom = rect.maxY - shown.maxY
        return cuts(corners.topLeading, left, top) || cuts(corners.topTrailing, right, top)
            || cuts(corners.bottomLeading, left, bottom) || cuts(corners.bottomTrailing, right, bottom)
    }

    public func radius(filling frame: CGRect) -> CGFloat? {
        let gaps = [rect.minX - frame.minX, rect.minY - frame.minY, rect.width - frame.width, rect.height - frame.height], radius = corners.topLeading
        guard gaps.allSatisfy({ abs($0) < 0.5 }), corners == LoomCornerGeometry(topLeading: radius, topTrailing: radius, bottomLeading: radius, bottomTrailing: radius) else { return nil }
        return radius
    }

    public func placed(at origin: CGPoint, scale: CGSize) -> LoomRoundedClip {
        let rect = CGRect(x: origin.x + self.rect.minX * scale.width, y: origin.y + self.rect.minY * scale.height, width: self.rect.width * scale.width, height: self.rect.height * scale.height)
        let factor = min(scale.width, scale.height)
        guard factor != 1 else { return LoomRoundedClip(rect, corners: corners, isContinuous: isContinuous) }
        let corners = LoomCornerGeometry(topLeading: self.corners.topLeading * factor, topTrailing: self.corners.topTrailing * factor,
                                         bottomLeading: self.corners.bottomLeading * factor, bottomTrailing: self.corners.bottomTrailing * factor)
        return LoomRoundedClip(rect, corners: corners, isContinuous: isContinuous)
    }

    package func moved(to rect: CGRect) -> LoomRoundedClip { LoomRoundedClip(rect, corners: corners.fitted(to: rect.size), isContinuous: isContinuous) }

    public func turned(by turn: LoomViewTurn, around center: CGPoint) -> LoomRoundedClip? {
        guard turn.degrees.remainder(dividingBy: 90) == 0 else { return nil }
        func corner(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
            let own = turn.undo(CGPoint(x: x, y: y), around: .zero)
            return own.y < 0 ? (own.x < 0 ? corners.topLeading : corners.topTrailing) : own.x < 0 ? corners.bottomLeading : corners.bottomTrailing
        }
        let seen = LoomCornerGeometry(topLeading: corner(-1, -1), topTrailing: corner(1, -1), bottomLeading: corner(-1, 1), bottomTrailing: corner(1, 1))
        return LoomRoundedClip(rect.box { turn.apply($0, around: center) }, corners: seen, isContinuous: isContinuous)
    }

    private func cuts(_ radius: CGFloat, _ x: CGFloat, _ y: CGFloat) -> Bool {
        let reach = isContinuous ? radius * Self.continuousReach : radius, dx = reach - x, dy = reach - y
        guard dx > 0, dy > 0 else { return false }
        return isContinuous || dx * dx + dy * dy > radius * radius + 0.01
    }
}
