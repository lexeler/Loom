import Foundation
import LoomCore

extension Screen {
    func remove(_ token: TokenList.Token, from e: Element) {
        type.tokens(e).removed.insert(token.part)
        if let action = e.style.onRemove { runtime.perform(action: action, on: e, arguments: [.int(token.id)], directInput: true) }
    }

    func stepTokens(_ field: Field, _ e: Element, _ name: String) -> Bool {
        guard e.kind == .tokenField, !isBusy(e), field.edit.marked == nil else { return false }
        let list = type.tokens(e), selection = field.edit.selection
        var tokens = list.kept
        let selected = field.token.flatMap { part in tokens.firstIndex { $0.part == part } }
        let step = LoomTokenStep(list.key(name, selected: selected != nil, typed: !field.edit.text.isEmpty), enabled: true,
                                 text: NSRange(location: selection.lowerBound, length: selection.count), selected: selected, count: tokens.count,
                                 removesAtStart: e.style.onRemove != nil && e.style.stepCount == 0)
        guard step.handled else { return false }
        switch step.action {
        case .keep: break
        case let .select(index): select(index.map { tokens[$0].part }, in: field)
        case .edit: select(nil, in: field)
        case .removeAtStart: if let action = e.style.onRemove { runtime.perform(action: action, on: e, arguments: [.null]) }
        case let .remove(index):
            let token = tokens.remove(at: index)
            if case let .select(next?) = LoomTokenStep.afterRemoving(index, count: tokens.count) { select(tokens[next].part, in: field) } else { select(nil, in: field) }
            remove(token, from: e)
        }
        return true
    }
}
