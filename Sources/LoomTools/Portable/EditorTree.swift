import Foundation
import LoomCore

struct EditorTreeModel {
    enum Reload: Equatable {
        case cells
        case hierarchy
    }

    private weak var expandedRoot: Element?
    private var loadedGeneration: Int?

    mutating func reload(root: Element?, generation: Int?, hasOffscreenRows: @autoclosure () -> Bool) -> Reload {
        if let generation, root === expandedRoot, loadedGeneration == generation, hasOffscreenRows() {
            return .cells
        }
        loadedGeneration = generation
        return .hierarchy
    }

    mutating func initialExpansion(for root: Element?) -> Element? {
        guard let root, root !== expandedRoot else { return nil }
        expandedRoot = root
        return root
    }

    static func retainedSelection(_ selected: Element?, root: Element?) -> Element? {
        guard let selected, selected.parent != nil || selected === root else { return nil }
        return selected
    }

    static func ancestors(of element: Element) -> [Element] {
        var parents: [Element] = []
        var parent = element.parent
        while let current = parent {
            parents.append(current)
            parent = current.parent
        }
        return parents.reversed()
    }

    static func label(_ element: Element) -> String {
        let id = element.style.id
        return id.isEmpty ? "\(element.kind)" : "\(element.kind) #\(id)"
    }

    static func flags(_ element: Element) -> String {
        var flags: [String] = []
        if element.style.hidden { flags.append("hidden") } else if !element.rendered { flags.append("culled") }
        if element.isLazy { flags.append("lazy \(element.rowCount)") }
        return flags.joined(separator: " ")
    }

    static func rows<Row>(root: Element, limit: Int, makeRow: (Element, Int, Int) -> Row) -> [Row] {
        var rows: [Row] = []
        func visit(_ element: Element, depth: Int) {
            guard rows.count < limit else { return }
            rows.append(makeRow(element, rows.count, depth))
            for child in element.children { visit(child, depth: depth + 1) }
        }
        visit(root, depth: 0)
        return rows
    }
}

struct EditorTreeState {
    private struct Opened { weak var element: Element? }

    private(set) var rows: [(element: Element, depth: Int)] = []
    private(set) var selected: Element?
    private var model = EditorTreeModel()
    private var opened: [ObjectIdentifier: Opened] = [:]
    private weak var root: Element?
    private var typed = (text: "", at: Date.distantPast)
    private var seen = (first: 0, height: 900.0)

    var selectedRow: Value { .int(selected.flatMap(row) ?? -1) }

    var labels: [String] { rows.map { String(repeating: "  ", count: $0.depth) + EditorTreeModel.label($0.element) } }

    func isOpen(_ element: Element) -> Bool { opened[ObjectIdentifier(element)]?.element === element }

    func row(of element: Element) -> Int? { rows.firstIndex { $0.element === element } }

    private mutating func set(_ element: Element, open: Bool, deep: Bool = false) {
        opened[ObjectIdentifier(element)] = open ? Opened(element: element) : nil
        if deep { element.children.forEach { set($0, open: open, deep: true) } }
    }

    private mutating func flatten() {
        var result: [(element: Element, depth: Int)] = []
        func visit(_ element: Element, _ depth: Int) {
            result.append((element, depth))
            if isOpen(element) { element.children.forEach { visit($0, depth + 1) } }
        }
        if let root { visit(root, 0) }
        rows = result
    }

    mutating func load(root: Element?, generation: Int?, scrolls: Bool) {
        let change = model.reload(root: root, generation: generation, hasOffscreenRows: scrolls)
        self.root = root
        if let first = model.initialExpansion(for: root) { ([first] + first.children).forEach { set($0, open: true) } }
        selected = EditorTreeModel.retainedSelection(selected, root: root)
        if let selected { reveal(selected) } else if change == .hierarchy { flatten() }
    }

    mutating func reveal(_ element: Element) {
        EditorTreeModel.ancestors(of: element).forEach { set($0, open: true) }
        selected = element
        flatten()
    }

    private mutating func toggle(_ element: Element, open: Bool, deep: Bool) {
        guard !element.children.isEmpty, open != isOpen(element) || deep else { return }
        set(element, open: open, deep: deep)
        flatten()
        if let selected, row(of: selected) == nil { self.selected = nil }
    }

    static func types(_ text: String) -> Bool { !text.isEmpty && text.allSatisfy { $0.isLetter || $0.isNumber || $0.isPunctuation || $0.isSymbol || $0 == " " } }

    mutating func type(_ text: String, at now: Date = Date()) {
        guard !rows.isEmpty, Self.types(text) else { return }
        let fresh = now.timeIntervalSince(typed.at) > 1
        typed = ((fresh ? "" : typed.text) + text.lowercased(), now)
        let start = max(0, (selected.flatMap(row) ?? -1) + (fresh ? 1 : 0))
        let order = (0..<rows.count).map { rows[(start + $0) % rows.count].element }
        if let found = order.first(where: { EditorTreeModel.label($0).lowercased().hasPrefix(typed.text) }) { selected = found }
    }

    mutating func handle(_ event: String, _ args: [Value]) {
        let index = args.first?.asInt, current = selected.flatMap(row)
        switch (event, args.first?.asString) {
        case ("select", _):
            selected = index.flatMap { rows.indices.contains($0) ? rows[$0].element : nil }
        case let ("type", text?): type(text)
        case ("seen", _): seen = (Int(args.first?.asDouble ?? 0) * 20, args.last?.asDouble ?? 0)
        case ("toggle", _):
            guard let index, rows.indices.contains(index) else { return }
            toggle(rows[index].element, open: !isOpen(rows[index].element), deep: args.last?.asList?.contains("option") == true)
        case ("key", "up"?), ("key", "down"?):
            let step = args.first?.asString == "up" ? -1 : 1
            guard !rows.isEmpty else { return }
            selected = rows[max(0, min(rows.count - 1, current.map { $0 + step } ?? (step > 0 ? 0 : rows.count - 1)))].element
        case ("key", "right"?), ("key", "left"?):
            if let selected { toggle(selected, open: args.first?.asString == "right", deep: false) }
        default: break
        }
    }

    func values(frame: (Element) -> CGRect, layers: (Element) -> Int) -> [(String, Value)] {
        let drawn = seen.first - 20..<seen.first + Int(seen.height / 22) + 40
        let list = rows.enumerated().map { index, row -> Value in
            let element = row.element, shown = drawn.contains(index) || element === selected, box = shown ? frame(element) : .zero
            return ["id": .string("row-\(index)"), "depth": .int(row.depth), "arrow": .string(element.children.isEmpty ? "" : isOpen(element) ? "▾" : "▸"),
                    "name": .string(EditorTreeModel.label(element)), "frame": .string(shown ? String(format: "%.0f, %.0f  %.0f×%.0f", box.minX, box.minY, box.width, box.height) : ""),
                    "layers": .string(shown ? "\(layers(element))" : ""), "flags": .string(EditorTreeModel.flags(element)), "dim": .bool(element.style.hidden || !element.rendered)]
        }
        return [("rows", .list(list)), ("selected", selectedRow), ("block", .int(seen.first / 20)), ("tall", .double(seen.height))]
    }
}
