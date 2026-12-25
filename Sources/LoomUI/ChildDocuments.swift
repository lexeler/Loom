import Foundation
import LoomCore

extension LoomView {
    func childDocumentControl(of e: Element) -> LoomChildDocumentControl? { natives[ObjectIdentifier(e)] as? LoomChildDocumentControl }

    func childDocumentsChanged(from old: [String: LoomChildDocument]) {
        if let register = LoomChildDocumentPolicy.mediaRegistration(hasDocuments: !childDocuments.isEmpty, hasFactory: media != nil) {
            if register { renderer.nativeKinds.insert(.media) } else { renderer.nativeKinds.remove(.media) }
        }
        textSystem.measureChildDocument = childDocuments.isEmpty ? nil : { [weak self] element, maxWidth in self?.measureChildDocument(element, maxWidth: maxWidth) }
        let changes = LoomChildDocumentChanges.compare(old, childDocuments)
        guard !changes.isEmpty else { return }
        var affected = false
        runtime.root.forEachDescendant { e in
            guard e.kind == .media, let change = changes[e.style.image] else { return }
            pendingChildViews.take(for: e)
            if change == .replaced, let control = releaseNativeControl(for: e) {
                control.removeHostedView()
                releasedNatives.remove(e)
            }
            e.invalidateLayout()
            affected = true
        }
        guard affected, committed else { return }
        renderer.detach(runtime.root)
        update(force: true)
    }
}
