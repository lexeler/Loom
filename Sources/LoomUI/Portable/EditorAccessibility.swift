import Foundation

public struct LoomEditorAccessibility {
    public let label: String?
    public let placeholder: String?
    public let value: String
    public let selection: NSRange
    public let selectedText: String
    public let lines: [NSRange]
    public let caret: Int
    public let caretLine: Int
    public let rightToLeft: [NSRange]

    public init(label: String?, placeholder: String?, value: String, selection: NSRange, selectedText: String, lines: [NSRange],
                caret: Int? = nil, caretIsUpstream: Bool = false, rightToLeft: [NSRange] = []) {
        self.label = label
        self.placeholder = placeholder
        self.value = value
        self.selection = selection
        self.selectedText = selectedText
        self.lines = lines
        self.rightToLeft = rightToLeft
        let caret = caret ?? NSMaxRange(selection), line = lines.lastIndex(where: { $0.location <= caret }) ?? 0
        self.caret = caret
        caretLine = caretIsUpstream ? max(0, line - 1) : line
    }

    public var anchor: Int { caret == selection.location ? NSMaxRange(selection) : selection.location }

    var characterCount: Int { value.utf16.count }
    var visibleCharacterRange: NSRange { NSRange(location: 0, length: characterCount) }

    func line(for index: Int) -> Int {
        lines.lastIndex(where: { $0.location <= index }) ?? 0
    }

    func range(forLine line: Int) -> NSRange {
        lines.indices.contains(line) ? lines[line] : NSRange(location: NSNotFound, length: 0)
    }

    func string(for range: NSRange) -> String? {
        let text = value as NSString
        guard range.location >= 0, range.location <= text.length, range.length >= 0, range.length <= text.length - range.location else { return nil }
        return text.substring(with: range)
    }

    func characterRange(at index: Int) -> NSRange {
        let text = value as NSString
        guard index >= 0, index < text.length else { return NSRange(location: NSNotFound, length: 0) }
        return text.rangeOfComposedCharacterSequence(at: index)
    }
}
