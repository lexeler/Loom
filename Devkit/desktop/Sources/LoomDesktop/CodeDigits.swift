import Foundation
import LoomCore

extension LoomCodeEntry {
    var caret: Int { digits.prefix(focused ?? restingFocus).reduce(0) { $1 == nil ? $0 : $0 + 1 } }

    func cell(at offset: Int) -> Int {
        if let focused, offset == caret { return focused }
        let filled = digits.indices.filter { digits[$0] != nil }
        return filled.indices.contains(offset) ? filled[offset] : restingFocus
    }

    mutating func show(_ code: String) {
        let incoming = Array(Self.digits(in: code).prefix(digits.count))
        guard incoming != digits.compactMap({ $0 }) else { return }
        for i in digits.indices { _ = set(i < incoming.count ? incoming[i] : nil, at: i) }
        if focused != nil { focused = restingFocus }
    }
}

final class CodeDigits {
    struct Digit {
        let text: Character
        let pose: LoomCodeDigitMotion.Pose
    }

    private struct Leaving {
        let text: Character
        let opacity: Double
        let start: Double

        func pose(at time: Double) -> LoomCodeDigitMotion.Pose { LoomCodeDigitMotion.leaving(at: time - start, from: opacity) }
    }

    private struct Cell {
        var text: Character?
        var start = -Double.infinity
        var leaving: [Leaving] = []

        func pose(at time: Double) -> LoomCodeDigitMotion.Pose { LoomCodeDigitMotion.entering(at: time - start) }

        mutating func show(_ next: Character?, at time: Double) {
            leaving.removeAll { !CodeDigits.isMoving(since: $0.start, at: time) }
            guard text != next else { return }
            if let text { leaving.append(Leaving(text: text, opacity: pose(at: time).opacity, start: time)) }
            (text, start) = (next, time)
        }
    }

    private var link: ElementLink
    private var cells: [Cell] = []
    var entry = LoomCodeEntry()

    init(_ e: Element) { link = e.link }

    private static func isMoving(since start: Double, at time: Double) -> Bool { time - start < LoomCodeDigitMotion.ease.duration }

    func follow(_ e: Element, text: String, caret: Int?) {
        if link !== e.link { (link, cells, entry) = (e.link, [], LoomCodeEntry()) }
        entry.resize(to: Field.limit(e))
        entry.show(text)
        entry.focused = caret.map(entry.cell)
    }

    func show(at time: Double) {
        let isNew = cells.isEmpty, count = entry.digits.count
        cells = Array(cells.prefix(count)) + Array(repeating: Cell(), count: max(0, count - cells.count))
        for i in cells.indices {
            let next = entry.text(at: i).first
            if isNew { cells[i].text = next } else { cells[i].show(next, at: time) }
        }
    }

    func digits(in cell: Int, at time: Double) -> [Digit] {
        let cell = cells[cell], leaving = cell.leaving.map { Digit(text: $0.text, pose: $0.pose(at: time)) }
        return leaving + (cell.text.map { [Digit(text: $0, pose: cell.pose(at: time))] } ?? [])
    }

    func isMoving(at time: Double) -> Bool {
        cells.contains { !$0.leaving.isEmpty || $0.text != nil && Self.isMoving(since: $0.start, at: time) }
    }
}

extension Access {
    func codeCells(_ e: Element) -> [Node] {
        let s = e.style, entry = screen.painter.digits(e).entry, count = entry.digits.count, pose = place(e), names = LoomCodeFieldNames(localized: screen.localized)
        let cells = LoomCodeCells(count: count, in: e.frame.size)
        let group = Node(element: e, screen: screen, role: .group, frame: pose.bounds(CGRect(origin: .zero, size: e.frame.size)), label: s.accessibilityLabel,
                         value: entry.code, help: s.accessibilityHelp, enabled: !s.disabled, allowed: .reveal)
        return [group] + (0..<count).map { index in
            Node(element: e, screen: screen, part: UInt32(index + 1), role: .field, frame: pose.bounds(cells.frame(index)), label: names.cell(index, of: count),
                 value: entry.text(at: index), enabled: !s.disabled, focused: index == entry.focused, allowed: s.disabled ? .reveal : [.focus, .reveal])
        }
    }
}

extension Painter {
    func digits(_ e: Element) -> CodeDigits {
        let digits = look(e).digits ?? CodeDigits(e), edit = field?.element === e ? field?.edit : nil
        digits.follow(e, text: edit?.text ?? texts.text(e), caret: edit?.selection.lowerBound)
        return digits
    }

    func code(_ e: Element, _ canvas: Canvas) {
        let digits = digits(e), outlined = digits.entry.outlined(isFocused: field?.element === e, locked: e.style.disabled)
        let cells = LoomCodeCells(count: digits.entry.digits.count, in: e.frame.size)
        digits.show(at: time)
        if digits.isMoving(at: time) { again(1.0 / 60) }
        let face = Face(family: Palette.monospaced, size: 24, weight: Palette.weight("medium"))
        let ink = palette.ink(.token(e.style.disabled ? "secondary" : "text"), "text")
        var corners = Radii(10)
        corners.isSmooth = true
        for index in 0..<cells.count {
            let c = shaken(e, cell: index, canvas), cell = cells.frame(index)
            c.fill(cell, corners, palette.ink(.token("surface"), "surface"), border: index == outlined ? 1 : 0, borderInk: palette.ink(.token("accent"), "accent"))
            for digit in digits.digits(in: index, at: time) where digit.pose.opacity > 0 {
                let block = type.line(String(digit.text), face, ink), pose = digit.pose
                let frame = LoomCodeDigitMotion(size: block.size, scale: scale).frame.offsetBy(dx: cell.minX, dy: cell.minY)
                var c = c
                c.alpha *= pose.opacity
                c.t = Affine.translation(Double(-frame.midX), Double(-frame.midY)).then(.scale(pose.scale, pose.scale))
                    .then(.translation(Double(frame.midX), Double(frame.midY) + pose.rise)).then(c.t)
                c.text(block, x: Double(frame.minX), y: Double(frame.minY), width: Double(frame.width), align: .start)
            }
        }
    }
}
