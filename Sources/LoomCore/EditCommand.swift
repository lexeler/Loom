public struct LoomAppText {
    public let key: String
    public let fallback: String

    public init(_ key: String, _ fallback: String) { (self.key, self.fallback) = (key, fallback) }

    public func text(_ localized: (String) -> String?) -> String {
        guard let text = localized(key), text != key else { return fallback }
        return text
    }
}

public enum LoomEditCommand: Hashable {
    case undo, redo, cut, copy, paste, delete, selectAll, copyLink
    case guess(String), noGuesses, ignoreSpelling, learnSpelling

    public static let editing: [LoomEditCommand] = [.undo, .redo, .cut, .copy, .paste, .delete, .selectAll]

    public var opensGroup: Bool { [.undo, .cut, .selectAll, .ignoreSpelling].contains(self) }

    public func title(_ localized: (String) -> String?) -> String {
        switch self {
        case .undo: LoomAppText("VoiceOver.Common.Undo", "Undo").text(localized)
        case .redo: LoomAppText("VoiceOver.Common.Redo", "Redo").text(localized)
        case .cut: LoomAppText("uRl-iY-unG.title", "Cut").text(localized)
        case .copy: LoomAppText("x3v-GG-iWU.title", "Copy").text(localized)
        case .paste: LoomAppText("gVA-U4-sdL.title", "Paste").text(localized)
        case .delete: LoomAppText("pa3-QI-u2k.title", "Delete").text(localized)
        case .selectAll: LoomAppText("Ruw-6m-B2m.title", "Select All").text(localized)
        case .copyLink: LoomAppText("Text.Context.Copy.Link", "Copy Link").text(localized)
        case let .guess(word): word
        case .noGuesses: "No Guesses Found"
        case .ignoreSpelling: "Ignore Spelling"
        case .learnSpelling: "Learn Spelling"
        }
    }
}
