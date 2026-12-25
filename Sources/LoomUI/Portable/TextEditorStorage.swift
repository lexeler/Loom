#if LOOM_PORTABLE
import Foundation

#if canImport(ObjectiveC)
class TextEditorStoredText: NSMutableAttributedString {
    private let stored = NSMutableAttributedString(string: "")

    override var string: String { stored.string }
    override var length: Int { stored.length }
    override var mutableString: NSMutableString { stored.mutableString }

    override func attributes(at location: Int, effectiveRange range: NSRangePointer?) -> [NSAttributedString.Key: Any] { stored.attributes(at: location, effectiveRange: range) }
    override func replaceCharacters(in range: NSRange, with text: String) { stored.replaceCharacters(in: range, with: text) }
    override func replaceCharacters(in range: NSRange, with text: NSAttributedString) { stored.replaceCharacters(in: range, with: text) }
    override func setAttributes(_ fields: [NSAttributedString.Key: Any]?, range: NSRange) { stored.setAttributes(fields, range: range) }
}

extension TextEditorStorage {
    static func empty() -> TextEditorStorage { TextEditorStorage() }
}
#else
typealias TextEditorStoredText = NSMutableAttributedString

extension TextEditorStorage {
    static func empty() -> TextEditorStorage { TextEditorStorage(string: "") }
}
#endif

final class TextEditorStorage: TextEditorStoredText {
    var onChange: ((_ range: NSRange, _ length: Int, _ characters: Bool) -> Void)?
    private var depth = 0

    private func change(_ range: NSRange, to length: Int, characters: Bool = true, _ body: () -> Void) {
        depth += 1
        body()
        depth -= 1
        if depth == 0 { onChange?(range, length, characters) }
    }

    private func style(_ range: NSRange, _ body: () -> Void) { change(range, to: range.length, characters: false, body) }

    override func replaceCharacters(in range: NSRange, with text: String) {
        change(range, to: text.utf16.count) { super.replaceCharacters(in: range, with: text) }
    }

    override func replaceCharacters(in range: NSRange, with text: NSAttributedString) {
        change(range, to: text.length) { super.replaceCharacters(in: range, with: text) }
    }

    override func insert(_ text: NSAttributedString, at location: Int) {
        change(NSRange(location: location, length: 0), to: text.length) { super.insert(text, at: location) }
    }

    override func append(_ text: NSAttributedString) {
        change(NSRange(location: length, length: 0), to: text.length) { super.append(text) }
    }

    override func deleteCharacters(in range: NSRange) {
        change(range, to: 0) { super.deleteCharacters(in: range) }
    }

    override func setAttributedString(_ text: NSAttributedString) {
        change(NSRange(location: 0, length: length), to: text.length) { super.setAttributedString(text) }
    }

    override func setAttributes(_ fields: [NSAttributedString.Key: Any]?, range: NSRange) {
        style(range) { super.setAttributes(fields, range: range) }
    }

    override func addAttribute(_ name: NSAttributedString.Key, value: Any, range: NSRange) {
        style(range) { super.addAttribute(name, value: value, range: range) }
    }

    override func addAttributes(_ fields: [NSAttributedString.Key: Any], range: NSRange) {
        style(range) { super.addAttributes(fields, range: range) }
    }

    override func removeAttribute(_ name: NSAttributedString.Key, range: NSRange) {
        style(range) { super.removeAttribute(name, range: range) }
    }
}
#endif
