import Foundation

public struct LoomTabGroupState {
    public struct Settings: Equatable {
        public let selected: Int
        public let reorder: Bool
        public let hidden: Bool

        public init(_ value: Value) {
            var fields = LoomRecord()
            if case let .record(record) = value { fields = record }
            selected = fields["selected"]?.asInt ?? 0
            reorder = fields["reorder"]?.isTruthy ?? false
            hidden = fields["hidden"]?.isTruthy ?? false
        }
    }

    public struct Contents: Equatable {
        public var size: CGSize = .zero
        public var keys: [ObjectIdentifier] = []
        public var ids: [String] = []

        public init(size: CGSize = .zero, keys: [ObjectIdentifier] = [], ids: [String] = []) { (self.size, self.keys, self.ids) = (size, keys, ids) }
    }

    public struct Change: Equatable {
        public let selects: Bool
        public let rebuilds: Bool
        public let cancels: Bool
    }

    public enum Drag: Equatable {
        case none
        case still
        case selects(moved: Bool)
        case reorders(started: Bool)
    }

    public enum Choice: Equatable {
        case selected(Int)
        case repeated(Int)
    }

    public static let previewScale: CGFloat = 1.15

    public let elastic: Bool
    public private(set) var contents = Contents()
    public private(set) var selectedIndex = 0
    public private(set) var allowsReordering = false
    public private(set) var gesture: LoomTabGroupGesture?
    public private(set) var previewIndex: Int?
    public var hasGlassLens = false

    public init(elastic: Bool) {
        self.elastic = elastic
    }

    public var count: Int { contents.keys.count }
    public var stretches: Bool { elastic && (!allowsReordering || hasGlassLens && reorderGesture == nil) }

    public var reorderGesture: LoomTabGroupGesture? {
        gesture.flatMap { $0.reordersTabs && $0.isDragging ? $0 : nil }
    }

    public var selectionGesture: LoomTabGroupGesture? {
        gesture.flatMap { $0.reordersTabs ? nil : $0 }
    }

    public var shownPosition: CGFloat { selectionGesture?.position ?? CGFloat(selectedIndex) }

    public func change(to settings: Settings, _ next: Contents, groupChanged: Bool) -> Change {
        let selects = Self.clamped(settings.selected, to: next.keys.count) != selectedIndex
        let rebuilds = next.size != contents.size || Set(next.keys) != Set(contents.keys)
        let interrupts = stretches && !allowsReordering && (selects || next.keys != contents.keys || next.ids != contents.ids)
        return Change(selects: selects, rebuilds: rebuilds, cancels: settings.hidden || rebuilds || groupChanged || interrupts || settings.reorder != allowsReordering)
    }

    public mutating func apply(_ settings: Settings, _ next: Contents) {
        allowsReordering = settings.reorder
        contents = next
        selectedIndex = Self.clamped(settings.selected, to: count)
    }

    public mutating func removeItems() {
        contents.keys = []
        contents.ids = []
    }

    public mutating func press(_ index: Int, at point: CGPoint, center: CGFloat, resting: CGFloat, timestamp: TimeInterval, in layout: LoomTabGroupLayout) {
        gesture = LoomTabGroupGesture(start: point, center: center, sourceIndex: index, pressedAt: timestamp, heldPosition: center == resting ? nil : layout.position(at: center))
    }

    public mutating func drag(to point: CGPoint, timestamp: TimeInterval, in layout: LoomTabGroupLayout) -> Drag {
        guard var gesture else { return .none }
        guard let drag = gesture.drag(to: point, timestamp: timestamp, layout: layout, canReorder: allowsReordering && count > 1) else { return .still }
        self.gesture = gesture
        return gesture.reordersTabs ? .reorders(started: drag.started) : .selects(moved: drag.changed)
    }

    public mutating func endGesture() -> LoomTabGroupGesture? {
        defer { gesture = nil }
        return gesture
    }

    public mutating func choose(_ gesture: LoomTabGroupGesture) -> Choice {
        let index = gesture.nearestIndex(count: count)
        guard index != selectedIndex else { return .repeated(index) }
        selectedIndex = index
        return .selected(index)
    }

    public mutating func reorder(_ gesture: LoomTabGroupGesture) {
        selectedIndex = gesture.indexAfterReorder(of: selectedIndex, count: count)
    }

    public mutating func updatePreview() -> Int? {
        let preview = selectionGesture.map { $0.nearestIndex(count: count) }
        guard preview != previewIndex else { return nil }
        previewIndex = preview
        return preview ?? -1
    }

    public func itemScale(_ index: Int, nativeLens: Bool, reduceMotion: Bool) -> CGFloat {
        guard !nativeLens, !reduceMotion, let selectionGesture else { return 1 }
        return index == selectionGesture.nearestIndex(count: count) ? Self.previewScale : 1
    }

    public func itemCenter(_ index: Int, width: CGFloat, in layout: LoomTabGroupLayout) -> CGFloat {
        if let position = gesture?.followedPosition(of: index) { return layout.selectionFrame(at: position, lifted: false, nativeLens: false).midX }
        return layout.restingCenter(of: gesture?.slot(of: index) ?? index, width: width)
    }

    private static func clamped(_ index: Int, to count: Int) -> Int { max(0, min(count - 1, index)) }
}
