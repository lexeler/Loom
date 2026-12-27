#if LOOM_PORTABLE
import Foundation
import LoomCore

public struct LoomHeldFocus {
    fileprivate weak var screen: Screen?
    public fileprivate(set) weak var element: Element?
    fileprivate let selection: Range<Int>?
    fileprivate let timeField: Int?
}

extension Screen {
    public func heldFocus() -> LoomHeldFocus? {
        if let element = painter.field?.element ?? painter.timeEntry?.element ?? focused {
            return LoomHeldFocus(screen: self, element: element, selection: painter.field?.edit.selection, timeField: painter.timeEntry?.index)
        }
        return nested.values.lazy.compactMap { $0.heldFocus() }.first
    }

    @discardableResult
    public func giveBack(_ held: LoomHeldFocus) -> Bool {
        guard wantedFocus == nil, !holdsKeyboard, let screen = held.screen, let e = held.element,
              !e.style.disabled, LoomFocusTraversal.isVisible(e, in: screen.runtime, forTab: false) else { return false }
        screen.focusControl(e)
        if let index = held.timeField { screen.painter.timeEntry?.select(index) }
        if let selection = held.selection, let field = screen.painter.field, field.element === e, !Field.takesKeys(e), selection.upperBound <= field.edit.length {
            screen.edit(3, session: field.session, range: selection, text: "", selected: nil)
        }
        return true
    }
}
#endif
