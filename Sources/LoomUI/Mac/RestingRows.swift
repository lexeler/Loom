import LoomCore

struct LoomRestingRows {
    private(set) var isOn = false
    private var resting = Set<ObjectIdentifier>(), awake = Set<ObjectIdentifier>()

    var count: Int { resting.count }

    mutating func turn(on: Bool) { isOn = on; awake.removeAll() }

    mutating func forget(_ row: Element) {
        if !resting.isEmpty { resting.remove(ObjectIdentifier(row)) }
        if !awake.isEmpty { awake.remove(ObjectIdentifier(row)) }
    }

    mutating func rest(_ row: Element) { resting.insert(ObjectIdentifier(row)) }
    mutating func stayAwake(_ row: Element) { awake.insert(ObjectIdentifier(row)) }

    func rests(_ row: Element) -> Bool { resting.contains(ObjectIdentifier(row)) }
    func isAwake(_ row: Element) -> Bool { !awake.isEmpty && awake.contains(ObjectIdentifier(Self.row(of: row) ?? row)) }

    static func isRow(_ e: Element) -> Bool {
        guard let parent = e.parent else { return false }
        if e.kind == .group && parent.kind == .forEach { return parent.isLazy || row(of: e) === e }
        return e.kind != .media && parent.kind != .forEach && parent.children.contains { $0.kind == .media } && row(of: e)?.parent?.isLazy == true
    }

    static func row(of element: Element) -> Element? {
        var outer: Element?, listRow: Element?
        for row in sequence(first: element, next: { $0.parent }) where row.kind == .group && row.parent?.kind == .forEach {
            outer = row
            if row.parent?.isLazy == true { listRow = row }
        }
        return listRow ?? outer
    }

    static func needsNoLayer(_ element: Element, opening: Bool = false) -> Bool {
        switch element.kind {
        case .vstack, .hstack, .zstack, .grid, .wrap, .group, .conditional, .forEach, .bind, .fits, .text, .image, .svg, .spacer, .divider, .button, .rect, .circle, .spinner: break
        case .scroll, .hscroll, .list, .hlist, .media, .textField: if !opening { return false }
        default: return false
        }
        guard opening || !element.isLazy, !element.isPager else { return false }
        guard element.hasExtendedStyle else { return true }
        let style = element.style
        return !style.belowNatives && !style.aboveNatives && style.flightSource.isEmpty && style.flightTargetId == nil
    }

    static func settle(_ element: Element) {
        element.touched = false; element.dirty = []; element.rendered = true
        for child in element.children where isFresh(child) { settle(child) }
    }

    static func isFresh(_ element: Element) -> Bool { element.touched || !element.rendered || !element.dirty.isEmpty }
}

extension Renderer {
    func leavesUndrawn(_ row: Element) -> Bool {
        guard !walkingPin, lifted == nil, row.parent?.pinnedRow?.row !== row, !restingRows.isAwake(row), needsNoLayers(row, onlyFresh: restingRows.rests(row)) else {
            if restingRows.rests(row) { detach(row) }
            return false
        }
        if !restingRows.rests(row) {
            if row.renderObject != nil || row.kind == .forEach || row.children.contains(where: { $0.rendered || $0.renderObject != nil }) { detach(row) }
            restingRows.rest(row)
        }
        LoomRestingRows.settle(row)
        return true
    }

    func needsNoLayers(_ element: Element, onlyFresh: Bool, opening: Bool = false) -> Bool {
        LoomRestingRows.needsNoLayer(element, opening: opening) && !isHostedElsewhere(element)
            && element.children.allSatisfy { onlyFresh && !LoomRestingRows.isFresh($0) || needsNoLayers($0, onlyFresh: onlyFresh, opening: opening) }
    }

    func restRows(_ on: Bool, in root: Element) {
        guard restingRows.isOn != on else { return }
        restingRows.turn(on: on)
        visitRows(root, resting: on)
    }

    private func visitRows(_ element: Element, resting: Bool) {
        if resting, LoomRestingRows.isRow(element), leavesUndrawn(element) { return }
        if !resting, restingRows.rests(element) { detach(element); element.touchToRoot(); return }
        for child in element.children { visitRows(child, resting: resting) }
    }

    func wake(_ element: Element) -> Bool {
        guard restingRows.isOn, restingRows.count > 0, let row = LoomRestingRows.row(of: element), !restingRows.isAwake(row) else { return false }
        let before = restingRows.count
        visitRows(row, resting: false)
        guard before != restingRows.count else { return false }
        restingRows.stayAwake(row)
        return true
    }
}
