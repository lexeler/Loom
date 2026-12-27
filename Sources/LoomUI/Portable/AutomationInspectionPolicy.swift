import Foundation
import LoomCore

enum AutomationInspectionPolicy {
    static func matchesTappableQuery(_ element: Element, query: String, lowercasedQuery: String) -> Bool {
        let style = element.style
        return style.id == query || (!style.secure && style.secretField.isEmpty && !style.text.isEmpty && style.text.lowercased().contains(lowercasedQuery))
    }

    static func findTappable(in root: Element, query: String, isInteractive: (Element) -> Bool) -> Element? {
        let q = query.lowercased()
        let matches = RenderedInspection.elements(in: root, limit: 64) {
            matchesTappableQuery($0, query: query, lowercasedQuery: q)
        }
        for m in matches where !isConcealed(m) {
            if let e = m.nearest(where: isInteractive) { return e }
            var found: Element?
            func visit(_ e: Element) {
                guard found == nil else { return }
                guard !e.style.hidden, e.style.opacity > 0 else { return }
                if isInteractive(e) { found = e; return }
                e.children.forEach(visit)
            }
            visit(m)
            if let f = found { return f }
        }
        return nil
    }

    static func isConcealed(_ element: Element) -> Bool {
        element.nearest { $0.style.hidden || $0.style.opacity <= 0 } != nil
    }
}
