import Foundation
import LoomCore

enum LoomTextMenuKind {
    case anywhere
    case linksOrSelection
}

struct LoomTextMenuSelection {
    let range: NSRange?
    let text: String
    let linkText: String?
    let attributedRange: NSRange?

    init?(kind: LoomTextMenuKind, string: NSString, selected: NSRange?, hasLink: Bool, linkRange: NSRange?, linkHeader: String?,
          selectionOnly: Bool, nativeSelection: Bool, word: () -> NSRange?) {
        func inside(_ range: NSRange) -> Bool { range.length > 0 && LoomShownTextSelection.holds(range, length: string.length) }
        if let selected, selected.location != NSNotFound, inside(selected) {
            range = selected
        } else if hasLink {
            range = linkRange
        } else {
            range = kind == .anywhere ? word().flatMap { inside($0) ? $0 : nil } : nil
        }
        if kind == .linksOrSelection, range == nil, !hasLink { return nil }
        let copied = range.flatMap { LoomShownTextSelection.copy(in: string, utf16: $0) }
        if range != nil, copied == nil { return nil }
        text = copied ?? linkHeader ?? (selectionOnly ? "" : string as String)
        linkText = linkRange.flatMap { LoomShownTextSelection.copy(in: string, utf16: $0) } ?? linkHeader
        attributedRange = range ?? (nativeSelection || linkHeader != nil ? nil : NSRange(location: 0, length: string.length))
    }
}
