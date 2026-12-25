import Foundation
import LoomCore

struct LoomHeldRow {
    let key: Value
    var offset: CGFloat
    var index: Int?

    init(key: Value, offset: CGFloat) {
        self.key = key
        self.offset = offset
    }

    init?(firstShownIn scroll: Element, of runtime: LoomRuntime) {
        for rows in runtime.lazyForEaches {
            guard let (owner, top) = rows.verticalListPlace, owner === scroll,
                  let (key, offset) = LoomRowSearch.firstShown(in: rows, from: scroll.scrollOffset.y - top, height: scroll.frame.height, key: { runtime.rowKey(of: $0) }) else { continue }
            self.init(key: key, offset: top + offset - scroll.scrollOffset.y)
            return
        }
        return nil
    }

    func place(in scroll: Element, restingAt resting: CGFloat? = nil, of runtime: LoomRuntime) -> (index: Int, target: CGFloat?)? {
        for rows in runtime.lazyForEaches {
            guard let (owner, top) = rows.verticalListPlace, owner === scroll, let found = runtime.lazyIndex(of: key, in: rows, hint: index), found < rows.rowOffsets.count else { continue }
            let target = min(max(0, top + rows.rowOffsets[found] - offset), scroll.maxScrollOffset)
            return (found, target == (resting ?? scroll.scrollOffset.y) ? nil : target)
        }
        return nil
    }

    func settledOffset(in scroll: Element, restingAt resting: CGFloat? = nil, of runtime: LoomRuntime) -> CGFloat? {
        for rows in runtime.lazyForEaches {
            guard let (owner, top) = rows.verticalListPlace, owner === scroll, let index, index < rows.rowOffsets.count, let row = rows.lazyRows?[index], runtime.rowKey(of: row) == key else { continue }
            let settled = top + rows.rowOffsets[index] - (resting ?? scroll.scrollOffset.y)
            return abs(settled - offset) > 0.01 ? settled : nil
        }
        return nil
    }
}
