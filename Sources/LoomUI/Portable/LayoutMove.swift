import Foundation
import LoomCore

struct LoomPaintedCell {
    let position: CGPoint
    let bounds: CGRect

    func cornerRadius(_ radius: CGFloat) -> CGFloat {
        min(radius, min(bounds.width, bounds.height) / 2)
    }
}

enum LoomLayoutMove: Equatable {
    case settled
    case curve
    case slide
    case implicit
    case residual
    case compensation

    static func next(structural: Bool, compensates: Bool, slides: Bool, isRow: Bool, shift: CGFloat, contentMoves: Bool,
                     isFree: @autoclosure () -> Bool, isMoving: @autoclosure () -> Bool) -> LoomLayoutMove {
        if structural {
            if slides { return .slide }
            guard isRow else { return .curve }
            return shift == 0 && isFree() && !isMoving() ? .implicit : .residual
        }
        return compensates && (shift != 0 || contentMoves || isMoving()) ? .compensation : .settled
    }

    var addsResidual: Bool { self == .residual || self == .compensation }
    var movesRow: Bool { self == .implicit || self == .residual }
}

extension Element {
    var enclosingRow: Element {
        var row = self
        while let parent = row.parent, !parent.isLazy { row = parent }
        return row
    }
}

extension LoomRowMotionOrigin {
    static func blockShift(of element: Element, in origins: [ObjectIdentifier: LoomRowMotionOrigin]) -> CGFloat? {
        let row = element.enclosingRow
        guard let list = row.parent, let origin = origins[ObjectIdentifier(list)], let index = row.locals.last?.asInt else { return nil }
        return origin.shift(of: index, count: list.rowCount)
    }

    static func entrance(of element: Element, in origins: [ObjectIdentifier: LoomRowMotionOrigin], center: CGPoint, size: CGSize) -> (center: CGPoint, size: CGSize)? {
        let row = element.enclosingRow
        guard let list = row.parent, let origin = origins[ObjectIdentifier(list)], let index = row.locals.last?.asInt,
              list.rowCount == origin.offsets.count else { return nil }
        return origin.place(of: index, offsets: list.rowOffsets, heights: list.rowHeightList, partHeight: row === element ? nil : element.frame.height, center: center, size: size)
    }
}

extension LoomRowMotionLinger {
    static func shift(of element: Element, in lingering: [ObjectIdentifier: LoomRowMotionLinger], now: @autoclosure () -> Double) -> (shift: CGFloat, linger: LoomRowMotionLinger)? {
        let row = element.enclosingRow
        guard let list = row.parent, let linger = lingering[ObjectIdentifier(list)], now() < linger.end,
              let index = row.locals.last?.asInt, let shift = linger.origin.shift(of: index, count: list.rowCount) else { return nil }
        return (shift, linger)
    }
}
