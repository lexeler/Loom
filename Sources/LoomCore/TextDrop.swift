import Foundation

public enum LoomTextDropAction: Equatable {
    case none
    case copy
    case move
    case generic
}

public struct LoomTextDropOffer {
    public var copy: Bool
    public var move: Bool
    public var generic: Bool

    public init(copy: Bool = false, move: Bool = false, generic: Bool = false) {
        (self.copy, self.move, self.generic) = (copy, move, generic)
    }
}

public enum LoomTextDrop {
    public static let threshold: CGFloat = 3

    public static func isInside(_ index: Int, dragged: NSRange?) -> Bool {
        guard let dragged else { return false }
        return index > dragged.location && index < NSMaxRange(dragged)
    }

    public static func action(offer: LoomTextDropOffer, fromSelf: Bool) -> LoomTextDropAction {
        if fromSelf, offer.move { return .move }
        if offer.copy { return .copy }
        return offer.generic ? .generic : .none
    }

    public static func movable(_ dragged: NSRange?, action: LoomTextDropAction, length: Int) -> NSRange? {
        guard action == .move, let dragged, NSMaxRange(dragged) <= length else { return nil }
        return dragged
    }

    public static func index(_ index: Int, afterRemoving dragged: NSRange) -> Int {
        index >= NSMaxRange(dragged) ? index - dragged.length : index
    }

    public static func removedAtTheEnd(_ dragged: NSRange?, movedAway: Bool, length: Int) -> NSRange? {
        guard movedAway, let dragged, NSMaxRange(dragged) <= length else { return nil }
        return dragged
    }

    public static func offer(withinApplication: Bool, isEditable: Bool) -> LoomTextDragOffer {
        LoomTextDragOffer(copy: true, move: isEditable && withinApplication, delete: isEditable && !withinApplication)
    }

    public static func range(_ dragged: NSRange, afterEditing edited: NSRange, changeInLength delta: Int) -> NSRange? {
        if NSMaxRange(edited) - delta <= dragged.location { return NSRange(location: dragged.location + delta, length: dragged.length) }
        return edited.location >= NSMaxRange(dragged) ? dragged : nil
    }
}

public struct LoomTextDragOffer: Equatable {
    public var copy: Bool
    public var move: Bool
    public var delete: Bool

    public init(copy: Bool = false, move: Bool = false, delete: Bool = false) {
        (self.copy, self.move, self.delete) = (copy, move, delete)
    }
}
