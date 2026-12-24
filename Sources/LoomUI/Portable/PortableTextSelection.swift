#if LOOM_PORTABLE
import Foundation
import LoomCore

public extension LoomView {
    var permitsTextSelection: (() -> Bool)? {
        get { surface.textRules.permits }
        set {
            surface.textRules.permits = newValue
            if !textSelectionPermitted { clearTextSelection() }
        }
    }

    var textSelectionColor: ((Element) -> LoomColor?)? {
        get { surface.textRules.color }
        set { surface.textRules.color = newValue }
    }

    var preservesTextSelectionOnThemeChange: Bool {
        get { true }
        set {}
    }

    var copyText: ((String) -> Bool)? {
        get { surface.textRules.copies }
        set { surface.textRules.copies = newValue }
    }

    internal var textSelectionPermitted: Bool { permitsTextSelection?() != false }

    var selectedTextRange: NSRange? {
        guard textSelectionPermitted, let range = surface.textSelection?.range, range.length > 0 else { return nil }
        return range
    }

    var selectedText: String? {
        guard let range = selectedTextRange, let text = surface.textSelection.flatMap({ surface.text(of: $0.element) }) else { return nil }
        return Range(range, in: text).map { String(text[$0]) }
    }

    func setTextSelection(_ element: Element?, _ range: NSRange) {
        guard let element, range.location != NSNotFound else {
            surface.textSelection = nil
            return
        }
        updateIfPending()
        guard textSelectionPermitted, let text = surface.text(of: element), LoomTextSelectionRules.holds(range, length: text.utf16.count) else { return }
        surface.textSelection = LoomSurfaceSelection(element, range)
    }

    func hasTextSelection(in element: Element) -> Bool { selectedTextRange != nil && surface.textSelection?.element === element }
    func clearTextSelection() { surface.textSelection = nil }
    func clearTextSelection(in element: Element) {
        if surface.textSelection?.element === element { clearTextSelection() }
    }

    func concealsSpoiler(at point: CGPoint) -> Bool { surface.text(at: point)?.isConcealed == true }
    func nativeParagraphLink(at point: CGPoint) -> (target: String, frame: CGRect)? { nativeParagraphText == nil ? nil : surface.text(at: point)?.link }
    func nativeParagraphWordRange(at point: CGPoint) -> NSRange? {
        guard textSelectionPermitted, nativeParagraphText != nil, let text = surface.text(at: point), !text.element.style.disabled else { return nil }
        return text.word
    }
}
#endif
