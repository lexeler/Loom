import Foundation
import LoomCore

struct EditMenu {
    enum Command: Hashable {
        case undo, redo, cut, copy, paste, delete, selectAll, copyLink
        case guess(String), noGuesses, ignoreSpelling, learnSpelling

        static let editing: [Command] = [.undo, .redo, .cut, .copy, .paste, .delete, .selectAll]

        var title: String {
            switch self {
            case .undo: return "Undo"
            case .redo: return "Redo"
            case .cut: return "Cut"
            case .copy: return "Copy"
            case .paste: return "Paste"
            case .delete: return "Delete"
            case .selectAll: return "Select All"
            case .copyLink: return "Copy Link"
            case let .guess(word): return word
            case .noGuesses: return "No Guesses Found"
            case .ignoreSpelling: return "Ignore Spelling"
            case .learnSpelling: return "Learn Spelling"
            }
        }

        var opensGroup: Bool { [.undo, .cut, .selectAll, .ignoreSpelling].contains(self) }
    }

    struct Misspelling {
        let range: Range<Int>
        let word: String
        let guesses: [String]

        var commands: [Command] { (guesses.isEmpty ? [.noGuesses] : guesses.map(Command.guess)) + [.ignoreSpelling, .learnSpelling] }
    }

    static let width = 160.0
    static let widest = 320.0
    static let row = 26.0
    static let lowestRow = 16.0
    static let inset = 5.0
    static let gap = 9.0
    static let spellingHeight = Double(Command.editing.count + 2) * row + gap * 4 + inset * 2
    static let corner = 8.0

    let panel = HostMenu.Panel()
    let enabled: Set<Command>
    let frame: CGRect
    let anchor: CGPoint
    let rightToLeft: Bool
    let misspelling: Misspelling?
    weak var owner: Screen?
    let rows: [(command: Command, frame: CGRect)]
    var selected: Command?
    var pressedInside = false
    fileprivate var opened: Double?
    fileprivate var closed: Double?
    private var keyboard = LoomMenuKeyboard(submenus: true)
    private(set) var copied: String?

    var isReady: Bool { !enabled.isEmpty }

    init(at p: CGPoint, copying text: String, link: Bool, in size: CGSize, rightToLeft: Bool) {
        let command = link ? Command.copyLink : .copy
        self.init(at: p, commands: [command], enabled: [command], in: size, rightToLeft: rightToLeft)
        copied = text
    }

    init(at p: CGPoint, commands: [Command] = Command.editing, enabled: Set<Command>, width: Double = Self.width, misspelling: Misspelling? = nil, in size: CGSize, rightToLeft: Bool = false) {
        self.rightToLeft = rightToLeft
        self.enabled = enabled
        self.misspelling = misspelling
        let width = min(width, Double(size.width)), gaps = Double(commands.dropFirst().filter(\.opensGroup).count) * Self.gap
        let row = min(Self.row, max(Self.lowestRow, (Double(size.height) - gaps - Self.inset * 2) / Double(commands.count)))
        var y = Self.inset
        let places = commands.map { command -> (Command, Double) in
            if command.opensGroup, command != commands.first { y += Self.gap }
            defer { y += row }
            return (command, y)
        }
        let height = y + Self.inset
        func fit(_ at: Double, _ length: Double, _ limit: Double) -> Double {
            max(0, at + length <= limit ? at : at - length >= 0 ? at - length : limit - length)
        }
        let before = Double(p.x) - width
        let origin = CGPoint(x: rightToLeft && before >= 0 ? before : fit(Double(p.x), width, Double(size.width)), y: fit(Double(p.y), height, Double(size.height)))
        frame = CGRect(origin: origin, size: CGSize(width: width, height: height))
        anchor = CGPoint(x: min(max(p.x, frame.minX), frame.maxX), y: min(max(p.y, frame.minY), frame.maxY))
        rows = places.map { ($0, CGRect(x: Double(origin.x) + Self.inset, y: Double(origin.y) + $1, width: width - Self.inset * 2, height: row)) }
    }

    func command(at p: CGPoint) -> Command? {
        rows.first { $0.frame.contains(p) && enabled.contains($0.command) }?.command
    }

    private var entries: [LoomMenuEntry] { rows.map { LoomMenuEntry(title: $0.command.title, enabled: enabled.contains($0.command)) } }
    private var selectedRow: Int? { rows.firstIndex { $0.command == selected } }

    mutating func press(_ key: String?) -> LoomMenuKeyboard.Action {
        if key == "space" { return .consume }
        let action = keyboard.press(LoomMenuKeyPress(key: key), entries: entries, selected: selectedRow)
        if case let .select(row) = action { selected = row.map { rows[$0].command } }
        return action
    }

    mutating func type(_ text: String, at time: Double) {
        if case let .search(row?) = keyboard.type(text, at: time, entries: entries, selected: selectedRow) { selected = rows[row].command }
    }

    func accessNodes(for screen: Screen) -> [Access.Node] {
        rows.enumerated().map { index, row in
            Access.Node(element: screen.runtime.root, screen: screen, part: UInt32(index), role: .menuItem, frame: screen.placement.bounds(row.frame), label: row.command.title,
                        enabled: enabled.contains(row.command), focused: selected == row.command, allowed: .press, panel: panel) { [weak screen] action, _ in
                if action == .press { screen?.choose(row.command) }
            }
        }
    }
}

extension EditMenu {
    mutating func open(at time: Double) { opened = opened ?? time }

    mutating func close(at time: Double) { closed = closed ?? time }

    func pose(at time: Double, still: Bool) -> (scale: Double, opacity: Double, radius: Double, isMoving: Bool)? {
        guard isReady, let opened, closed == nil || !still else { return nil }
        let bubble = still ? nil : LoomMenuBubble.frame(at: time - opened, restingRadius: CGFloat(Self.corner), size: frame.size)
        let fade = closed.map { LoomMenuBubble.fadeOpacity(at: time - $0) } ?? 1
        guard let fade else { return nil }
        return (Double(bubble?.scale ?? 1), Double(bubble?.opacity ?? 1) * fade, Double(bubble?.radius ?? CGFloat(Self.corner)), bubble != nil || closed != nil)
    }
}

extension Painter {
    func editMenus(on canvas: Canvas) {
        closingMenu?.close(at: time)
        menu?.open(at: time)
        let still = reducesMotion || PressFades.areInstant
        if let closingMenu, !paint(closingMenu, still: still, on: canvas) { self.closingMenu = nil }
        if let menu { paint(menu, still: still, on: canvas) }
    }

    @discardableResult
    private func paint(_ menu: EditMenu, still: Bool, on canvas: Canvas) -> Bool {
        guard let pose = menu.pose(at: time, still: still) else { return false }
        var canvas = canvas
        let x = Double(menu.anchor.x), y = Double(menu.anchor.y)
        canvas.t = Affine.translation(-x, -y).then(.scale(pose.scale, pose.scale)).then(.translation(x, y)).then(canvas.t)
        canvas.alpha *= pose.opacity
        paint(menu, radius: pose.radius, on: canvas)
        if pose.isMoving { again(1.0 / 60) }
        return true
    }

    private func paint(_ menu: EditMenu, radius: Double, on canvas: Canvas) {
        let radii = Radii(radius), type = menu.owner?.type ?? type, palette = type.palette, face = palette.face(.init())
        canvas.shadow(menu.frame, radius: radius, dx: 0, dy: 4, blur: 14, Ink(0, 0, 0, 0.24))
        canvas.fill(menu.frame, radii, palette.ink(.token("card"), "card").opaque(1), border: 0.5, borderInk: palette.ink(.token("separator"), "separator"))
        for (command, frame) in menu.rows {
            if command.opensGroup, command != menu.rows.first?.command {
                canvas.fill(CGRect(x: frame.minX + 5, y: frame.minY - CGFloat(EditMenu.gap / 2), width: frame.width - 10, height: 1), palette.ink(.token("separator"), "separator"))
            }
            let selected = menu.selected == command
            if selected { canvas.fill(frame, Radii(5), palette.ink(.token("accent"), "accent")) }
            let ink = selected ? Ink(1, 1, 1) : palette.ink(.token("text"), "text").faded(menu.enabled.contains(command) ? 1 : 0.35)
            let title = type.line(command.title, face, ink)
            canvas.text(title, x: Double(frame.minX) + 10, y: Double(frame.midY - title.size.height / 2), width: Double(frame.width) - 20, align: menu.rightToLeft ? .end : .start)
        }
    }
}
