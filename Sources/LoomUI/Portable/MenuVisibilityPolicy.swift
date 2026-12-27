import CLoomBridge
import LoomCore
import Foundation

public enum LoomContextMenuKeyEquivalent: String {
    case none = "", cmds = "⌘S", cmdc = "⌘C", cmde = "⌘E", cmdr = "⌘R"
}

enum LoomMenuVisibilityPolicy {
    static func isShown<Item>(_ items: [Item], excluding names: [String],
                              presenter: (Item) -> (closed: Bool, name: String?)?) -> Bool {
        items.contains { item in
            guard let active = presenter(item) else { return false }
            if loomRustControls { return loom_menu_visible(active.closed, active.name.map(names.contains) ?? false) }
            if active.closed { return false }
            return active.name.map { !names.contains($0) } ?? true
        }
    }

    static func visibleBounds(betterInside: Bool, isFullScreen: Bool, ownerFrame: @autoclosure () -> CGRect,
                              screenVisibleFrame: @autoclosure () -> CGRect) -> CGRect {
        (loomRustControls ? loom_menu_owner(betterInside, isFullScreen) : betterInside || isFullScreen) ? ownerFrame() : screenVisibleFrame()
    }

    static func title(_ title: String, removeTail: Bool) -> String {
        if loomRustControls { let n = loom_menu_title(title.count, removeTail); return n == 0 ? title : String(title.prefix(n)) + "…" }
        return removeTail && title.count > 30 ? String(title.prefix(30)) + "…" : title
    }

    static func equal<State: Equatable>(_ title: String, _ state: State, to otherTitle: String, _ otherState: State) -> Bool {
        loomRustControls ? loom_menu_equal(title == otherTitle, state == otherState) : title == otherTitle && state == otherState
    }
}
