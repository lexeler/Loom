#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

extension LoomView {
    var nativeKinds: Set<NodeKind> { context.makeNativeControl == nil ? [] : context.nativeControls.union([.searchField, .tokenField]) }

    func makeControl(_ element: Element, _ changed: @escaping (Value) -> Void) -> LoomNativeControl? {
        guard element.kind != .media else { return makeChildDocumentControl(element) ?? media?(element, changed) }
        let control = context.makeNativeControl?(element, changed)
        if let input = control as? LoomNativeTextInput { attach(input, to: element) }
        return control
    }

    func nativeChanged(_ element: Element, _ value: Value) {
        LoomNativeControlChange.apply(value, to: element, in: runtime) { tapPointArguments($0, nil) }
        if LoomNativeControlChange.flushes(element) { updateIfPending() }
    }

    private func attach(_ input: LoomNativeTextInput, to element: Element) {
        input.onSubmit = { [weak self, weak element] text in
            guard let self, let element else { return }
            let secret = element.style.secretField
            if !secret.isEmpty { self.secretField(secret).onSubmit?(text) }
            guard let action = element.style.onTap else { return }
            self.runtime.perform(action: action, on: element, arguments: secret.isEmpty ? [.string(text)] : [])
        }
        guard !element.style.secretField.isEmpty, let secret = input as? LoomSecretInput else { return }
        secretField(element.style.secretField).attach(secret) { [weak self, weak input] in
            guard let window = self?.window, let target = (input as? LoomFocusTargetProvider)?.focusTarget else { return false }
            return window.makeFirstResponder(target)
        }
    }

    var focusedControl: Element? {
        guard let target = window?.focusTarget, let slots else { return nil }
        let view = (target as? LoomViewInput)?.view ?? target as? LoomHostView
        return mountedControls.first { element in
            slots.focusTarget(of: element) === target || slots.host(of: element)?.hostView.map { view?.isDescendant(of: $0) == true } == true
        }
    }

    func observeControlFocus() {
        controlFocus.map(NotificationCenter.default.removeObserver)
        controlFocus = nil
        guard let window, !nativeKinds.isEmpty, runtime.document.slot(named: Self.focusedFieldSlot) != nil else { return }
        controlFocus = NotificationCenter.default.addObserver(forName: LoomViewWindow.didChangeFocusNotification, object: window, queue: nil) { [weak self] _ in self?.publishFocusedControl() }
        publishFocusedControl()
    }

    private static let focusedFieldSlot = "$focusedField"

    private func publishFocusedControl() {
        guard let id = FocusPlan.published(focusedControl, after: publishedControl) else { return }
        publishedControl = id
        if focusedOwnInput == nil { runtime.set(Self.focusedFieldSlot, .string(id)) }
    }

    func inputTarget(of element: Element) -> LoomFocusTarget { slots?.focusTarget(of: element) ?? focusTarget(of: element) }

    public func hostsControl(_ element: Element) -> Bool { element.kind != .media && nativeView(for: element) != nil }

    @discardableResult
    public func focusHostedControl(_ element: Element) -> Bool {
        guard hostsControl(element), let window, let target = slots?.focusTarget(of: element) else { return false }
        return window.makeFirstResponder(target)
    }
}
#endif
