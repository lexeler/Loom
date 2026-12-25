import Foundation
import LoomCore

enum LoomUnseenMotion {
    static let moves = ["position", "bounds", "transform", "cornerRadius"]
    private static let harmless = Set(moves + ["appear", "appearOpacity"])

    static func staysOutside(_ shown: CGRect, reaching reach: CGRect, running keys: @autoclosure () -> [String]?, now: () -> CGRect?) -> Bool {
        guard !overlap(reach, shown) else { return false }
        guard let keys = keys() else { return true }
        guard keys.allSatisfy(harmless.contains), let now = now() else { return false }
        return !overlap(reach.union(now), shown)
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> Bool {
        a.minX < b.maxX && b.minX < a.maxX && a.minY < b.maxY && b.minY < a.maxY
    }

    static func shown(from presented: CGRect, at offset: CGPoint, size: CGSize, ahead: ClosedRange<CGFloat>?) -> CGRect {
        let rect = presented.union(CGRect(origin: offset, size: size))
        guard let ahead else { return rect }
        return rect.union(CGRect(x: offset.x, y: ahead.lowerBound, width: size.width, height: ahead.upperBound - ahead.lowerBound + size.height))
    }
}
