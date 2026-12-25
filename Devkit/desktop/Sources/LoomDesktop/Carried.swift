#if LOOM_PORTABLE
import Foundation
import LoomCore
@_spi(LoomDesktop) import LoomUI

extension Screen {
    struct Carried {
        let view: LoomReloadState
        let field: (id: String, selection: Range<Int>)?
        var slots: [String: Value] { view.slots }

        init(_ screen: Screen) {
            view = LoomReloadState(screen.runtime)
            field = screen.painter.field.flatMap { field in
                field.element.flatMap(LoomFocusTraversal.fieldId).map { ($0, field.edit.selection) }
            }
        }
    }

    func restore(_ carried: Carried) {
        for _ in 0..<4 {
            guard let row = carried.view.rowOffset(in: runtime) else { break }
            place(row.scroll, at: CGPoint(x: row.scroll.scrollOffset.x, y: row.offset))
            relayout()
        }
        carried.view.restoreScrolls(in: runtime, place)
        relayout()
        guard let field = carried.field else { return }
        wantFocus(field.id, selectAll: false)
        if let edited = painter.field, edited.element.flatMap(LoomFocusTraversal.fieldId) == field.id, field.selection.upperBound <= edited.edit.length {
            edited.edit.select(field.selection)
        }
    }

    private func place(_ scroll: Element, at offset: CGPoint) {
        scroll.scrollOffset = CGPoint(x: min(max(0, offset.x), max(0, scroll.contentSize.width - scroll.frame.width)), y: min(max(0, offset.y), scroll.maxScrollOffset))
        scroll.sticksToBottom = scroll.scrollOffset.y >= scroll.maxScrollOffset - 0.5
    }
}
#endif
