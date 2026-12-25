import Foundation
import LoomCore
import LoomGeometry

public protocol LoomDocumentTextInputBase: AnyObject {
    var selection: NSRange { get }
    var markedRange: NSRange { get }
    var accessibility: LoomEditorAccessibility { get }
    func setAccessibilityLabel(_ label: String?)
    func accessibilitySelect(_ range: NSRange)
    func accessibilityRect(for range: NSRange) -> CGRect
    func insert(_ text: String, replacing range: NSRange)
    func mark(_ text: String, selecting selection: NSRange, replacing range: NSRange)
    func unmark()
    func rect(for proposedRange: NSRange) -> (rect: CGRect, range: NSRange)?
    func index(at point: CGPoint) -> Int
    func handleKey(_ event: LoomPlatformEvent) -> Bool
}

public extension LoomDocumentTextInputBase {
    func setAccessibilityLabel(_ label: String?) {}
    func handleKey(_ event: LoomPlatformEvent) -> Bool { false }
}

public enum LoomDocumentTextInputPolicy {
    public static let requiredActionNames: Set<String> = [
        "cut:", "paste:", "undo:", "redo:", "toggleBoldface:", "toggleItalics:", "toggleUnderline:"
    ]

    public static let optionalActionNames: Set<String> = [
        "delete:", "pasteAsPlainText:", "toggleContinuousSpellChecking:", "toggleGrammarChecking:", "toggleAutomaticSpellingCorrection:", "toggleAutomaticQuoteSubstitution:",
        "toggleAutomaticDashSubstitution:", "toggleAutomaticTextReplacement:", "checkSpelling:", "showGuessPanel:", "ignoreSpelling:", "changeSpelling:",
        "toggleSmartInsertDelete:", "toggleAutomaticLinkDetection:", "toggleAutomaticDataDetection:", "uppercaseWord:", "lowercaseWord:", "capitalizeWord:",
        "replaceQuotesInSelection:", "replaceDashesInSelection:", "replaceTextInSelection:", "orderFrontSubstitutionsPanel:", "startSpeaking:", "stopSpeaking:"
    ]

    public static func validationResult(_ validation: Bool?, allows: Bool?) -> Bool {
        validation ?? allows ?? true
    }
}
