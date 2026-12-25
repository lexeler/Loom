import Foundation

public struct LoomTokenStep: Equatable, Sendable {
    public enum Key: Sendable { case left, right, deleteBackward, insertNewline }
    public enum Action: Equatable, Sendable { case keep, select(Int?), edit, remove(Int), removeAtStart }

    public let action: Action
    public let handled: Bool

    private init(_ action: Action, handled: Bool) {
        self.action = action
        self.handled = handled
    }

    public init(_ key: Key?, enabled: Bool, text: NSRange, selected: Int?, count: Int, removesAtStart: Bool) {
        if !enabled || key == .insertNewline {
            self.init(.keep, handled: true)
        } else if text.length > 0 {
            self.init(.select(nil), handled: false)
        } else if text.location > 0 {
            self.init(.keep, handled: false)
        } else {
            switch (key, selected) {
            case let (.left?, index?): self.init(.select(max(index - 1, 0)), handled: true)
            case (.left?, nil): self.init(count > 0 ? .select(count - 1) : .keep, handled: true)
            case let (.right?, index?): self.init(index + 1 == count ? .edit : .select(index + 1), handled: true)
            case let (.deleteBackward?, index?): self.init(.remove(index), handled: true)
            case (.deleteBackward?, nil) where count > 0: self.init(.select(count - 1), handled: true)
            case (.deleteBackward?, nil) where removesAtStart: self.init(.removeAtStart, handled: true)
            default: self.init(.keep, handled: false)
            }
        }
    }

    public static func afterRemoving(_ index: Int, count: Int) -> Action {
        count == 0 || index == count ? .edit : .select(min(index, count - 1))
    }
}
