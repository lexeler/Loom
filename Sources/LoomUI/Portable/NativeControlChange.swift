import Foundation
import LoomCore

enum LoomNativeControlChange {
    static func apply(_ value: Value, to e: Element, in runtime: LoomRuntime, tapPoint: (Element) -> [Value]) {
        guard e.style.secretField.isEmpty else { return editSecret(value, of: e, in: runtime) }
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

    static func editSecret(_ value: Value, of e: Element, in runtime: LoomRuntime) {
        if let action = e.style.onChange { runtime.perform(action: action, on: e, arguments: [LoomSecretEdit.report(value)]) }
    }

    static func submit(_ text: String, of e: Element, in runtime: @autoclosure () -> LoomRuntime, field: LoomSecretField?, willPerform: () -> Void = {}) {
        guard e.style.secretField.isEmpty else { return submitSecret(text, of: e, in: runtime(), field: field) }
        guard let action = e.style.onTap else { return }
        willPerform()
        runtime().perform(action: action, on: e, arguments: [.string(text)])
    }

    static func submitSecret(_ text: String, of e: Element, in runtime: @autoclosure () -> LoomRuntime, field: LoomSecretField?) {
        field?.onSubmit?(text)
        if let action = e.style.onTap { runtime().perform(action: action, on: e) }
    }

    static func flushes(_ e: Element) -> Bool { e.kind == .searchField || e.kind == .keyEntry }

    static func isMeasuredByHost(_ e: Element, theme: LoomTheme) -> Bool {
        switch e.kind {
        case .media, .tokenField, .chart, .chartLegend: return false
        case .segments: return MetalGlassSegmentSize(name: e.style.glassSize) == nil && !e.style.overlapping
            && LoomSegmentsLabels(e, themed: theme.compactSegmentStyle).compactStyle == nil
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
