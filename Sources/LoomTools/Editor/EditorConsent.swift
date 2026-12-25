import Foundation
import LoomCore

extension LoomEditorView {
    public static var consent: LoomEditorConsent? {
        get { LoomEditorConsent.installed }
        set { LoomEditorConsent.installed = newValue }
    }

    public static func recheckConsent() {
        for editor in liveEditors.allObjects {
            editor.recheckConsent()
        }
        LoomPreviewPane.recheckConsent()
    }

    public var configuration: LoomEditorConfiguration { config }


    func consentState(_ document: Document, source: String) -> LoomEditorConsentState {
        LoomEditorView.consent?.check(self, document, source) ?? .allowed
    }

    func recheckConsent() {
        if let blocked = blockedCompilation {
            applyCompilation(.success(blocked))
        } else if let compilation {
            applyCompilation(.success(compilation))
        }
    }

    func reviewConsent() {
        guard let blocked = blockedCompilation, let consent = LoomEditorView.consent else { return }
        consent.review(self, blocked.document, blocked.source) { [weak self] in
            guard let self else { return }
            if self.blockedCompilation?.source == blocked.source {
                self.applyCompilation(.success(blocked))
            } else {
                self.compile(immediately: true)
            }
        }
    }
}
