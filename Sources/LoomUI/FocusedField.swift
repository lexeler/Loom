import LoomCore

extension LoomView {
    static let focusedFieldSlot = FocusPlan.focusedFieldSlot

    func publishFocusedField() {
        FocusPlan.publish(focusedInputElement, after: publishedFocusedField, in: runtime) { publishedFocusedField = $0 }
    }

    var focusedInputElement: Element? {
        FocusPlan.input(isInWindow: isInWindow, responding: respondingInputElement, focused: focused)
    }
}
