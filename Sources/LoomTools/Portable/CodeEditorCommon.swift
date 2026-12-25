import Foundation
import LoomCompiler

enum CodeColors {
    static func text(dark: Bool) -> UInt32 { dark ? 0xE5E9F0 : 0x1B1F27 }

    static func token(_ kind: LoomCodeToken.Kind, dark: Bool) -> UInt32 {
        switch kind {
        case .keyword, .literal: return dark ? 0xF472B6 : 0xA626A4
        case .view: return dark ? 0x67D8FF : 0x0E6BA8
        case .string, .interpolation: return dark ? 0xFF8E7A : 0xC43326
        case .number: return dark ? 0xE9D27B : 0x175CD3
        case .comment: return dark ? 0x707D8F : 0x7B8794
        case .symbol: return dark ? 0x8E9BB0 : 0x52606D
        case .enumCase: return dark ? 0xC099FF : 0x6D28D9
        case .binding: return dark ? 0xFFB463 : 0xB45309
        case .library: return dark ? 0x5DD8FF : 0x0B4F79
        case .member: return dark ? 0x67B7A4 : 0x326D74
        case .state, .key: return dark ? 0xA167E6 : 0x6C36A9
        }
    }
}

struct CodeCompletionSource {
    var data = LoomCompletionData() {
        didSet {
            scope = nil
            libraryNames = Set(data.libraries.map(\.name))
            if !data.cachesDocumentSymbols { data.enableDocumentSymbolCaching() }
        }
    }
    var jsonItems: [LoomCompletionItem] = []
    private(set) var libraryNames: Set<String> = []
    private var scope: LoomCompletionScope?

    init() { data.enableDocumentSymbolCaching() }

    mutating func forgetScope() { scope = nil }

    mutating func indexed() -> LoomCompletionData {
        let kept = scope ?? LoomCompletionScope()
        scope = kept
        var data = data
        data.indexScope = kept
        return data
    }
}

extension LoomCodeEditorView {
    public enum Language {
        case loom
        case json
        case plain

        var syntax: CodeTyping.Syntax {
            switch self {
            case .loom: return .loom
            case .json: return .json
            case .plain: return .plain
            }
        }
    }

    public var completion: LoomCompletionData {
        get { completionSource.data }
        set {
            completionSource.data = newValue
            completionChanged()
        }
    }

    public var jsonCompletions: [LoomCompletionItem] {
        get { completionSource.jsonItems }
        set { completionSource.jsonItems = newValue }
    }

    var indexedCompletion: LoomCompletionData { window == nil ? completion : completionSource.indexed() }

    public func completions(_ text: String, cursor: Int) -> (range: NSRange, items: [LoomCompletionItem]) {
        switch language {
        case .loom:
            let result = LoomCompletion.complete(text, cursor: cursor, data: indexedCompletion)
            return (result.range, result.items)
        case .json:
            return CodeJSONCompletion.complete(text, cursor: cursor, items: jsonCompletions)
        case .plain:
            return (NSRange(location: cursor, length: 0), [])
        }
    }

    public static func classify(_ text: String, language: Language, libraries: Set<String> = []) -> [LoomCodeToken] {
        LoomCodeToken.classify(text, syntax: language.syntax, libraries: libraries)
    }

    public static func changedLines(from old: String, to new: String) -> Set<Int> { CodeLineChanges.lines(from: old, to: new) }
}
