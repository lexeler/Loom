import Foundation
import LoomCompiler
import LoomCore
import LoomUI
#if LOOM_PORTABLE
import LoomNavigation
#else
import AppKit
#endif

public struct LoomEditorConfiguration {
    public var title: String
    public var source: String
    public var context: LoomUIContext
    public var prelude: String?
    public var completion: LoomCompletionData
    public var initialState: [String: Value]
    public var themes: [(name: String, theme: LoomTheme)]
    public var widths: [CGFloat]
    public var validate: ((Document) -> String?)?
    public var save: ((String) throws -> Void)?
    public var revertSource: (() -> String?)?
    public var trust: LoomTrust = .user
    public var isolatedCompiler: ((String) throws -> Document)?
    public var moduleResolver: LoomModuleResolver?
    public var sourceID: String?
    public var media: LoomNativeControlFactory?
    public var images: LoomImageSource?
    public var scenarioFile: LoomScenarioFile?
    public var documentScope: LoomDocumentScope?
    public var compilesSource = true
    public var validatesBeforePreview = false
    public var highlightsSyntax = true
    public var plainStatus: ((String) -> String?)?
    public var layoutStore: LoomEditorLayoutStore = .shared
    public var consentKey: String?
    public var trustedSource: String?
#if !LOOM_PORTABLE
    public var demoTools: LoomDemoTools?
    public var attach: ((LoomEditorView) -> Void)?
#endif

    public init(title: String, source: String, context: LoomUIContext, prelude: String? = nil, completion: LoomCompletionData = LoomCompletionData(), initialState: [String: Value] = [:], themes: [(name: String, theme: LoomTheme)] = [], widths: [CGFloat] = [380, 480, 640], validate: ((Document) -> String?)? = nil, save: ((String) throws -> Void)? = nil, revertSource: (() -> String?)? = nil) {
        self.title = title
        self.source = source
        self.context = context
        self.prelude = prelude
        self.completion = completion
        self.initialState = initialState
        self.themes = themes
        self.widths = widths
        self.validate = validate
        self.save = save
        self.revertSource = revertSource
    }
}

public protocol LoomConsentSubject: AnyObject {
    var configuration: LoomEditorConfiguration { get }
#if LOOM_PORTABLE
    var window: LoomViewWindow? { get }
#else
    var window: NSWindow? { get }
#endif
}

public struct LoomEditorConsent {
    public static var installed: LoomEditorConsent?

    public var check: (LoomConsentSubject, Document, String) -> LoomEditorConsentState
    public var review: (LoomConsentSubject, Document, String, @escaping () -> Void) -> Void

    public init(check: @escaping (LoomConsentSubject, Document, String) -> LoomEditorConsentState,
                review: @escaping (LoomConsentSubject, Document, String, @escaping () -> Void) -> Void) {
        self.check = check
        self.review = review
    }
}
