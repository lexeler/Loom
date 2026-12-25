import Foundation
import LoomCore

extension LoomView {
    @_spi(LoomTools) public func tap(_ element: Element, at local: CGPoint? = nil) {
        activate(element, at: local)
    }

    @_spi(LoomTools) public func findTappable(_ query: String) -> Element? {
        AutomationInspectionPolicy.findTappable(in: runtime.root, query: query, isInteractive: isInteractive)
    }

    @_spi(LoomTools) public func inspectionRows() -> [[String: Any]] { LoomViewInspection(self).inspectionOfEverything() }

    @_spi(LoomTools) public func layoutFindings(safeArea: CGRect? = nil) -> [[String: Any]] {
        LoomElementIndex(inspectionRows()).validate(safeArea: safeArea ?? bounds, dark: theme.isDark)
    }

    @_spi(LoomTools) public func agentTree(limit: Int, details: Bool = false, element: String? = nil, question: String? = nil, tokens: Int = 8000, analysis: Bool = false) -> [[String: Any]] {
        LoomViewInspection(self).inspectionTree(ElementInspectionQuery(limit: limit, details: details, element: element, question: question, tokens: tokens, analysis: analysis))
    }

    private func reach(_ element: Element) -> LoomElementReach {
        LoomElementReach(element, in: bounds) { self.drawnFrameInRoot($0) }
    }

    private static let reachAdvice = LoomElementReach.Advice(outside: "scroll to it with scroll(…) or set width and height in the mock file",
                                                             clipped: "scroll to it with scroll(…, id:)")

    @_spi(LoomTools) public func automationVisible(_ element: Element) -> Bool { reach(element).isVisible }

    @_spi(LoomTools) public func automationHiddenReason(_ element: Element) -> String? {
        reach(element).hiddenReason(Self.reachAdvice)
    }

    @_spi(LoomTools) public func automationTapProblem(_ element: Element) -> String? {
        reach(element).tapProblem(Self.reachAdvice, responds: isInteractive)
    }

    @_spi(LoomTools) public func automationTap(_ element: Element, at local: CGPoint? = nil) -> Bool {
        guard automationVisible(element) else { return false }
        if element.style.disabled && element.kind == .button { return true }
        guard isInteractive(element) else { return element.style.disabled }
        tap(element, at: local)
        return true
    }

    @_spi(LoomTools) public func automationType(_ input: String, into element: Element) -> Bool {
        if !element.style.secretField.isEmpty { return automationTypeSecret(input, into: element) }
        guard AutomationActionPolicy.canType(visible: automationVisible(element), disabled: element.style.disabled,
                                             isTextField: element.kind == .textField || element.kind == .searchField,
                                             hasBindingOrChange: element.style.binding != nil || element.style.onChange != nil) else { return false }
        let value = Value.string(element.style.text + input)
        if element.style.binding != nil {
            runtime.writeBinding(element, value)
        } else if let action = element.style.onChange {
            runtime.perform(action: action, on: element, arguments: [value])
        }
        return true
    }

    func activate(_ e: Element, directInput: Bool = false, action: Int32? = nil, at local: CGPoint? = nil, turning side: Bool? = nil) {
        if e.kind == .button && e.style.disabled || runtime.hasBusy && e.isInBusySubtree { return }
        activeElement = e
        if e.kind == .toggle, !e.style.disabled {
            let newValue = Value.bool(side ?? (e.style.value == 0))
            if e.style.binding != nil {
                runtime.writeBinding(e, newValue)
            } else if action == nil, let a = e.style.onChange {
                runtime.perform(action: a, on: e, arguments: [newValue], directInput: directInput)
                return
            }
        }
        if let a = action ?? e.style.onTap { runtime.perform(action: a, on: e, arguments: action == nil ? tapPointArguments(e, local) : [], directInput: directInput) }
    }
}
