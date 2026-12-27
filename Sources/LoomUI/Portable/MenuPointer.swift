import CLoomBridge
import Foundation
import LoomCore

enum LoomMenuPointer {
    static func rows(in root: Element, entries: [LoomMenuEntry], at point: CGPoint, includingHighlight: Bool,
                     rect: (Element) -> CGRect) -> (hovered: Int?, highlighted: Int?) {
        var elements: [String: Element] = [:]
        func collect(_ element: Element) {
            let id = element.style.id
            if id.hasPrefix("menu."), elements[id] == nil { elements[id] = element }
            for child in element.children where element.hostsChosenAlternative(child) { collect(child) }
        }
        collect(root)

        return LoomMenuSubtree.pointerRows(rects: { index in
            elements["menu.\(index)"].map(rect)
        }, entries: entries, at: point, includingHighlight: includingHighlight)
    }

    static func openingPressTarget<Level>(dragged: Bool, levels: [Level], contains: (Level) -> Bool,
                                          row: (Level) -> Int?) -> (Level, Int)? {
        if loomRustControls {
            let i = loom_menu_last_level(levels.map { contains($0) ? 1 : 0 }, levels.count, dragged)
            return i < 0 ? nil : row(levels[i]).map { (levels[i], $0) }
        }
        guard dragged, let level = levels.last(where: contains), let row = row(level) else { return nil }
        return (level, row)
    }
}
