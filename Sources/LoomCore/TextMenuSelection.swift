import CLoomBridge
import Foundation

public enum LoomTextMenuKind: Equatable {
    case anywhere, linksOrSelection

    public static func of(_ element: Element, hasLinks: () -> Bool) -> Self? {
        func inheritsLink() -> Bool {
            guard hasLinks() else { return false }
            var parent = element.parent
            while let current = parent { if current.style.onLink != nil { return true }; parent = current.parent }
            return false
        }
        if loomRustControls {
            let local = element.style.onLink != nil
            let kind = loom_text_menu_kind(element.kind == .text, element.style.hidden, local, !local && element.kind == .text && !element.style.hidden && inheritsLink(), element.style.selectable)
            return kind == 1 ? .anywhere : kind == 2 ? .linksOrSelection : nil
        }
        guard element.kind == .text, !element.style.hidden else { return nil }
        if element.style.onLink != nil || inheritsLink() { return .anywhere }
        return element.style.selectable ? .linksOrSelection : nil
    }
}

public struct LoomTextMenuSelection {
    public let range: NSRange?, text: String, linkText: String?, attributedRange: NSRange?

    public init?(kind: LoomTextMenuKind, string: NSString, selected: NSRange?, hasLink: Bool, linkRange: NSRange?, linkHeader: String?,
                 selectionOnly: Bool, nativeSelection: Bool, word: () -> NSRange?) {
        func inside(_ range: NSRange) -> Bool { range.length > 0 && LoomShownTextSelection.holds(range, length: string.length) }
        let plan = loomRustControls ? loom_text_menu_plan(kind == .anywhere, selected?.location ?? -1, selected?.length ?? 0, string.length, hasLink, linkHeader != nil, selectionOnly, nativeSelection) : nil
        if let plan {
            guard plan.source != 0 else { return nil }
            range = plan.source == 1 ? selected : plan.source == 2 ? linkRange : word().flatMap { inside($0) ? $0 : nil }
        } else if let selected, selected.location != NSNotFound, inside(selected) { range = selected }
        else if hasLink { range = linkRange }
        else { range = kind == .anywhere ? word().flatMap { inside($0) ? $0 : nil } : nil }
        if plan == nil, kind == .linksOrSelection, range == nil, !hasLink { return nil }
        let copied = range.flatMap { LoomShownTextSelection.copy(in: string, utf16: $0) }
        if range != nil, copied == nil { return nil }
        text = copied ?? linkHeader ?? ((plan?.all ?? !selectionOnly) ? string as String : "")
        linkText = linkRange.flatMap { LoomShownTextSelection.copy(in: string, utf16: $0) } ?? linkHeader
        attributedRange = range ?? ((plan?.attributed ?? (!nativeSelection && linkHeader == nil)) ? NSRange(location: 0, length: string.length) : nil)
    }
}
