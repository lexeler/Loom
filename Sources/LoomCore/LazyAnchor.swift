import Foundation

public struct LoomLazyAnchor {
    public weak var list: Element?
    public let key: Value
    public let path: [Int]
    public let origin: Element

    public static func capture(for element: Element, in runtime: LoomRuntime) -> LoomLazyAnchor? {
        var path: [Int] = []
        var current = element
        while let parent = current.parent {
            if parent.isLazy {
                guard let key = runtime.rowKey(of: current), key != .null else { return nil }
                return LoomLazyAnchor(list: parent, key: key, path: path.reversed(), origin: element)
            }
            guard let index = parent.children.firstIndex(where: { $0 === current }) else { return nil }
            path.append(index)
            current = parent
        }
        return nil
    }

    public static func isAttached(_ element: Element, in runtime: LoomRuntime) -> Bool {
        element.topmostParent === runtime.root
    }

    public static func rowKey(above element: Element, in runtime: LoomRuntime) -> Value? {
        let row = element.enclosingRow
        return row.parent == nil ? nil : runtime.rowKey(of: row)
    }

    public func resolve(current: Element?, in runtime: LoomRuntime) -> Element {
        if let current, Self.isAttached(current, in: runtime), Self.rowKey(above: current, in: runtime) == key {
            return current
        }
        if let list, Self.isAttached(list, in: runtime),
           let row = list.children.first(where: { runtime.rowKey(of: $0) == key }) {
            var candidate: Element? = row
            for index in path {
                guard let parent = candidate, parent.children.indices.contains(index) else {
                    candidate = nil
                    break
                }
                candidate = parent.children[index]
            }
            if let candidate, candidate.node == origin.node { return candidate }
        }
        return origin
    }
}
