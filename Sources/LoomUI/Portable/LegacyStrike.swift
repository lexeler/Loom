import Foundation
import LoomCore

struct LoomLegacyStrike: Equatable {
    let range: NSRange
    let cap: CGFloat
    let ink: Int?
    let color: LoomColor?

    static func cap(_ font: LoomFont) -> NSNumber {
        NSNumber(value: Double(font.capHeight))
    }
}

extension LoomLegacyStrike {
    static func extractStrikes(_ string: NSAttributedString, base: LoomFont) -> (NSAttributedString, [LoomLegacyStrike]) {
        let all = NSRange(location: 0, length: string.length)
        var found = false
        string.enumerateAttributes(in: all, options: []) { attributes, _, stop in
            if attributes[.strikethroughStyle] != nil || attributes[LoomCoreTextBackend.legacyStrikeKey] != nil {
                found = true
                stop.pointee = true
            }
        }
        guard found else { return (string, []) }
        let out = string.mutableCopy() as! NSMutableAttributedString
        out.enumerateAttributes(in: all, options: []) { attributes, range, _ in
            guard attributes[.strikethroughStyle] != nil || attributes[LoomCoreTextBackend.legacyStrikeKey] != nil else { return }
            out.removeAttribute(.strikethroughStyle, range: range)
            out.addAttribute(LoomCoreTextBackend.legacyStrikeKey, value: cap(LoomFont.attribute(attributes[.font]) ?? base), range: range)
        }
        var strikes: [LoomLegacyStrike] = []
        out.enumerateAttributes(in: all, options: []) { attributes, range, _ in
            guard let cap = attributes[LoomCoreTextBackend.legacyStrikeKey] as? NSNumber else { return }
            strikes.append(LoomLegacyStrike(range: range, cap: CGFloat(cap.doubleValue), ink: attributes[LoomCoreTextBackend.inkKey] as? Int, color: LoomCoreTextBackend.foregroundColor(attributes)))
        }
        return (out, strikes)
    }
}
