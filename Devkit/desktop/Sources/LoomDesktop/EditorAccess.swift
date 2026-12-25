#if os(Linux) || os(Windows)
import Foundation
import LoomCore
@_spi(LoomDesktop) import LoomUI

extension FieldSpeech {
    init?(_ text: LoomEditorAccessibility, isFocused: Bool, in area: CGRect, frame: (NSRange) -> CGRect) {
        let value = text.value
        guard !value.utf8.contains(0) else { return nil }
        func byte(_ offset: Int) -> Int { value.utf8.distance(from: value.startIndex, to: String.Index(utf16Offset: min(offset, value.utf16.count), in: value)) }
        let backwards = text.rightToLeft.map { byte($0.location)..<byte(NSMaxRange($0)) }
        let runs = LoomFieldTextRuns(value, lineStarts: text.lines.isEmpty ? [0] : text.lines.map { byte($0.location) }) { _, bytes in backwards.contains { $0.contains(bytes.lowerBound) } }
        self.init(runs: runs)
        guard isFocused else { return }
        boxes = runs.runs.indices.map { index -> Box? in
            let offsets = runs.offsets(in: index), run = runs.runs[index]
            guard let first = offsets.first, let last = offsets.last else { return nil }
            let count = offsets.count - 1, shown = run.endsWithBreak ? offsets[count - 1] : last
            let whole = frame(NSRange(location: first, length: shown - first))
            guard whole.insetBy(dx: -1, dy: 0).intersects(area) else { return nil }
            return Box(frame: whole, characters: (0..<count).map { at -> (x: Double, width: Double) in
                guard offsets[at + 1] <= shown else { return (Double(whole.width), 0) }
                let own = frame(NSRange(location: offsets[at], length: offsets[at + 1] - offsets[at]))
                return (Double(run.isBackwards ? whole.maxX - own.maxX : own.minX - whole.minX), Double(own.width))
            })
        }
        selection = (runs.position(of: text.anchor, line: text.selection.length == 0 ? text.caretLine : nil), runs.position(of: text.caret, line: text.caretLine))
    }
}

extension Screen {
    var spokenEditor: LoomDocumentTextInput? {
        hostingView.flatMap { $0.isAccessibilityHidden || $0.hostAccessibilityIsElement?() == false ? nil : $0.documentTextInput }
    }

    func editorNode(_ node: Access.Node, of view: LoomView, _ input: LoomDocumentTextInput) -> Access.Node {
        var node = node
        let isFocused = view.window?.focusTarget === view
        node.focused = isFocused
        node.allowed.insert(.focus)
        guard node.role != .secret else {
            (node.value, node.range, node.text) = ("", nil, nil)
            return node
        }
        let text = input.accessibility
        if node.label.isEmpty { node.label = text.placeholder ?? "" }
        (node.role, node.value) = (.area, text.value)
        node.text = FieldSpeech(text, isFocused: isFocused, in: node.frame) { view.convert(input.accessibilityRect(for: $0), to: nil) }
        if node.enabled, node.text != nil { node.allowed.insert(.select) }
        return node
    }

    func performEditor(_ known: Access.Node, _ now: Access.Node, _ action: Access.Action, text choice: String) -> Bool {
        guard action == .focus || action == .select, now.enabled, let view = hostingView, let input = spokenEditor else { return false }
        if action == .focus { return view.window?.makeFirstResponder(view) == true }
        guard now.role != .secret, input.markedRange.location == NSNotFound, let speech = now.text, speech.runs == known.text?.runs, let (anchor, caret) = speech.spots(choice) else { return true }
        _ = view.window?.makeFirstResponder(view)
        input.accessibilitySelect(NSRange(location: min(anchor.offset, caret.offset), length: abs(anchor.offset - caret.offset)))
        return true
    }
}
#endif
