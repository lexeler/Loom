public enum LoomTextDirection {
    private static let limit = 4096

    public static func containsRightToLeft(_ text: String) -> Bool {
        text.unicodeScalars.contains { belongsToRightToLeftScript($0) || $0.value == 0x200F }
    }

    public static func startsRightToLeft(_ text: String) -> Bool {
        firstStrongDirection(text.unicodeScalars) ?? false
    }

    public static func isRightToLeftLine(_ index: Int, lineLimit: Int?, starts: Bool, contains: Bool) -> Bool {
        lineLimit == index + 1 ? contains : starts
    }

    static func isRightToLeft(_ text: String) -> Bool {
        text.utf16.count <= limit && startsRightToLeft(text)
    }

    public static func lines(_ text: String, starts: [Int]) -> [Bool] {
        guard containsRightToLeft(text) else { return starts.map { _ in false } }
        var paragraphs: [(start: Int, isRightToLeft: Bool)] = [], isRightToLeft = false
        for paragraph in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let start = text.utf8.distance(from: text.startIndex, to: paragraph.startIndex)
            isRightToLeft = firstStrongDirection(paragraph.unicodeScalars) ?? isRightToLeft
            paragraphs.append((start, isRightToLeft))
        }
        return starts.map { line in paragraphs.last { $0.start <= line }?.isRightToLeft ?? false }
    }

    private static func firstStrongDirection(_ scalars: some Sequence<Unicode.Scalar>) -> Bool? {
        var isolates = 0
        for scalar in scalars {
            switch scalar.value {
            case 0x2066...0x2068: isolates += 1
            case 0x2069: isolates = max(0, isolates - 1)
            default: if isolates == 0, let decided = strongDirection(scalar) { return decided }
            }
        }
        return nil
    }

    private static func strongDirection(_ scalar: Unicode.Scalar) -> Bool? {
        switch scalar.value {
        case 0x200E: return false
        case 0x200F, 0x061C: return true
        default: return isLetter(scalar) ? belongsToRightToLeftScript(scalar) : nil
        }
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return false
        }
    }

    private static func belongsToRightToLeftScript(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: return true
        default: return false
        }
    }
}
