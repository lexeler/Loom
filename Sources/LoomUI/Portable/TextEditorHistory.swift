import Foundation

protocol TextEditorHistory: AnyObject {
    var closesPendingGroup: (() -> Void)? { get set }
    var hasPendingGroup: (() -> Bool)? { get set }
    var allowsChanges: (() -> Bool)? { get set }
    var didApply: (() -> Void)? { get set }
    var canUndo: Bool { get }
    var canRedo: Bool { get }
    var groupingLevel: Int { get }
    func beginUndoGrouping()
    func endUndoGrouping()
    func undo()
    func redo()
    func register(for editor: LoomTextEditor, _ action: @escaping (LoomTextEditor) -> Void)
    func removeAllActions()
    func removeActions(of editor: LoomTextEditor)
}

final class TextEditorUndoStack: TextEditorHistory {
    private enum Action {
        case edit(Held, (LoomTextEditor) -> Void)
        case hosted(() -> Void)

        func isEdit(of editor: LoomTextEditor) -> Bool {
            guard case let .edit(held, _) = self else { return false }
            return held.editor === editor
        }

        func run() {
            switch self {
            case let .edit(held, action): held.editor.map(action)
            case let .hosted(action): action()
            }
        }
    }

    private struct Held { weak var editor: LoomTextEditor? }

    private enum Phase {
        case editing
        case undoing
        case redoing
    }

    static let limit = 100

    var closesPendingGroup: (() -> Void)?
    var hasPendingGroup: (() -> Bool)?
    var allowsChanges: (() -> Bool)?
    var didApply: (() -> Void)?
    private(set) var groupingLevel = 0
    private var phase = Phase.editing
    private var open: [Action] = []
    private var undone: [[Action]] = []
    private var redone: [[Action]] = []

    var isApplying: Bool { phase != .editing }
    var canUndo: Bool { allowsChanges?() != false && (hasPendingGroup?() == true || !undone.isEmpty) }
    var canRedo: Bool { allowsChanges?() != false && !redone.isEmpty }

    func beginUndoGrouping() { groupingLevel += 1 }

    func endUndoGrouping() {
        guard groupingLevel > 0 else { return }
        groupingLevel -= 1
        if groupingLevel == 0 { closeStep() }
    }

    func register(for editor: LoomTextEditor, _ action: @escaping (LoomTextEditor) -> Void) {
        add(.edit(Held(editor: editor), action))
    }

    func register(_ action: @escaping () -> Void) { add(.hosted(action)) }

    private func add(_ action: Action) {
        open.append(action)
        if phase == .editing { redone.removeAll() }
        if groupingLevel == 0 { closeStep() }
    }

    func removeAllActions() {
        open.removeAll()
        undone.removeAll()
        redone.removeAll()
    }

    func removeActions(of editor: LoomTextEditor) {
        func others(_ step: [Action]) -> [Action] { step.filter { !$0.isEdit(of: editor) } }
        open = others(open)
        undone = undone.map(others).filter { !$0.isEmpty }
        redone = redone.map(others).filter { !$0.isEmpty }
    }

    func undo() { apply(.undoing) { undone.popLast() } }
    func redo() { apply(.redoing) { redone.popLast() } }

    private func apply(_ next: Phase, _ step: () -> [Action]?) {
        guard allowsChanges?() != false, phase == .editing else { return }
        closesPendingGroup?()
        phase = next
        beginUndoGrouping()
        for action in (step() ?? []).reversed() { action.run() }
        endUndoGrouping()
        phase = .editing
        didApply?()
    }

    private func closeStep() {
        guard !open.isEmpty else { return }
        if phase == .undoing { redone.append(open) } else { undone.append(open) }
        open = []
        if undone.count > Self.limit { undone.removeFirst() }
    }
}
