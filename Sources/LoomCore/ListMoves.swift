import Foundation

package struct LoomListMove {
    package struct Travel: Equatable {
        let moves: Bool
        package let startsOnScreen: Bool
        package let endsOnScreen: Bool

        package func crossfades(whenSeenThroughout: Bool) -> Bool {
            moves && (startsOnScreen || endsOnScreen) && (whenSeenThroughout || !startsOnScreen || !endsOnScreen)
        }
    }

    package let list: Element
    package let key: Value
    package let oldRow: Element?
    package let oldY: CGFloat
    package let oldHeight: CGFloat
    package let oldScrollOffset: CGFloat

    package init(_ move: LoomLazyRowMove, in scroll: Element, top: CGFloat) {
        let heights = move.list.rowHeightList
        list = move.list
        key = move.key
        oldRow = move.row
        oldY = top + move.oldOffset - scroll.scrollOffset.y
        oldHeight = move.row?.locals.last?.asInt.flatMap { heights.indices.contains($0) ? heights[$0] : nil } ?? 0
        oldScrollOffset = scroll.scrollOffset.y
    }

    package func travel(to index: Int, in scroll: Element, top: CGFloat) -> Travel? {
        guard list.rowOffsets.indices.contains(index), list.rowHeightList.indices.contains(index) else { return nil }
        let y = top + list.rowOffsets[index] - scroll.scrollOffset.y, screen = scroll.frame.height
        return Travel(moves: abs(oldY - y) > 0.001, startsOnScreen: oldRow != nil && oldY < screen && oldY + oldHeight > 0,
                      endsOnScreen: y < screen && y + list.rowHeightList[index] > 0)
    }
}

package struct LoomListRowCrossfade {
    package let outgoing: Element?
    package let incoming: Element?
    package let visibleOrigin: Bool
    package let scrollShift: CGFloat

    package init(outgoing: Element?, incoming: Element?, visibleOrigin: Bool, scrollShift: CGFloat) {
        (self.outgoing, self.incoming, self.visibleOrigin, self.scrollShift) = (outgoing, incoming, visibleOrigin, scrollShift)
    }

    package func snapshotTarget<Layer: AnyObject>(isAttached: (Layer) -> Bool) -> Layer? {
        guard visibleOrigin, let outgoing else { return nil }
        func projectedLayer(_ element: Element) -> Layer? {
            if let layer = element.renderObject as? Layer, isAttached(layer) { return layer }
            for child in element.children {
                if let layer = projectedLayer(child) { return layer }
            }
            return nil
        }
        return projectedLayer(outgoing)
    }
}
