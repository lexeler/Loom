import Foundation
import LoomCore

enum LoomNativeControlChange {
    static func apply(_ value: Value, to e: Element, in runtime: LoomRuntime, tapPoint: (Element) -> [Value]) {
        if !e.style.secretField.isEmpty {
            if let action = e.style.onChange { runtime.perform(action: action, on: e, arguments: [LoomSecretEdit.report(value)]) }
            return
        }
        if e.kind == .tokenField, case let .record(fields) = value, let removed = fields["removed"] {
            if let action = e.style.onRemove { runtime.perform(action: action, on: e, arguments: [removed]) }
            return
        }
        if let entered = entered(value, in: e) {
            if e.style.binding != nil {
                runtime.writeBinding(e, entered, newValue: value)
            } else if let action = e.style.onChange {
                runtime.perform(action: action, on: e, arguments: [value])
            }
            return
        }
        if e.style.binding != nil {
            runtime.writeBinding(e, value)
        } else if let action = e.style.onChange {
            runtime.perform(action: action, on: e, arguments: [value])
        } else if e.kind == .toggle || e.kind == .segments, let action = e.style.onTap {
            runtime.perform(action: action, on: e, arguments: e.kind == .toggle ? tapPoint(e) : [value])
        } else if let owner = sequence(first: e, next: \.parent).dropFirst().first(where: { $0.style.onTap != nil }), let action = owner.style.onTap {
            runtime.perform(action: action, on: owner, arguments: tapPoint(owner))
        }
    }

    static func flushes(_ e: Element) -> Bool { e.kind == .searchField || e.kind == .keyEntry }

    static func isMeasuredByHost(_ e: Element) -> Bool {
        switch e.kind {
        case .media, .tokenField, .chart, .chartLegend: return false
        case .segments: return e.style.glassSize.isEmpty && !e.style.overlapping
        default: return true
        }
    }

    private static func entered(_ value: Value, in e: Element) -> Value? {
        guard case let .record(fields) = value else { return nil }
        switch e.kind {
        case .codeField: return fields["code"]
        case .textField: return fields["text"]
        default: return nil
        }
    }
}
