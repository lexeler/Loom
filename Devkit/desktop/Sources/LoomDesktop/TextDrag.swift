import CLoomHost
import Foundation
import LoomCore

final class TextDrag {
    enum Origin {
        case field(Field, FieldSpot)
        case text(TextSelection)
    }

    private static let labelLength = 60
    private static let edge: CGFloat = 12

    let origin: Origin
    let text: String
    let label: String
    let start: CGPoint
    private let edit: LoomTextEdit?
    private(set) var isActive = false
    private(set) var pointer: CGPoint
    private(set) var copies = false
    private var isOverItself = false
    private(set) var target: (field: Field, spot: FieldSpot)?
    var cancelScroll: () -> Void = {}

    init(_ origin: Origin, _ text: String, from start: CGPoint) {
        (self.origin, self.text, self.start, pointer) = (origin, text, start, start)
        let line = LoomSingleLine.flattened(text)
        label = line.count > Self.labelLength ? line.prefix(Self.labelLength) + "\u{2026}" : line
        if case let .field(field, _) = origin { edit = field.edit } else { edit = nil }
    }

    var cursor: UInt32 {
        guard let target else { return UInt32(isOverItself ? LOOM_CURSOR_ARROW : LOOM_CURSOR_NOT_ALLOWED) }
        return UInt32(moved(in: target.field) == nil ? LOOM_CURSOR_DRAG_COPY : LOOM_CURSOR_ARROW)
    }

    func isCurrent(with focused: Field?) -> Bool {
        guard case let .field(field, _) = origin else { return true }
        return field === focused && field.edit == edit
    }

    func lift(at p: CGPoint) -> Bool {
        if !isActive { isActive = hypot(p.x - start.x, p.y - start.y) >= LoomTextDrop.threshold }
        return isActive
    }

    func leave(at p: CGPoint, copying: Bool) {
        cancelScroll()
        (pointer, copies, isOverItself, target) = (p, copying, false, nil)
    }

    func aim(at spot: FieldSpot, in field: Field) {
        isOverItself = source(in: field).map { LoomTextDrop.isInside(spot.offset, dragged: NSRange(location: $0.lowerBound, length: $0.count)) } ?? false
        target = isOverItself ? nil : (field, spot)
    }

    func moved(in field: Field) -> Range<Int>? {
        let range = source(in: field)
        return LoomTextDrop.action(offer: LoomTextDropOffer(copy: true, move: !copies), fromSelf: range != nil) == .move ? range : nil
    }

    private func source(in field: Field) -> Range<Int>? {
        guard case let .field(source, _) = origin, source === field else { return nil }
        return edit?.selection
    }

    static func pull(_ p: CGPoint, in area: CGRect) -> CGPoint {
        func distance(_ at: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            let zone = min(edge, (high - low) / 4)
            return at < low + zone ? at - low - zone : max(0, at - high + zone)
        }
        return CGPoint(x: distance(p.x, area.minX, area.maxX), y: distance(p.y, area.minY, area.maxY))
    }
}
