import Foundation

public enum LoomTextAlignment: UInt8, Hashable {
    case leading
    case center
    case trailing
    case natural
    case naturalTrailing

    package func flush(startsRightToLeft: Bool, containsRightToLeft: Bool, mode: LoomTextLineMode, wrapsBeforeTruncating: Bool,
                       index: Int, lineLimit: Int?) -> CGFloat {
        switch self {
        case .leading: return 0
        case .center: return 0.5
        case .trailing: return 1
        case .natural, .naturalTrailing:
            let rightAligned = mode == .standard && !wrapsBeforeTruncating && index + 1 == lineLimit ? containsRightToLeft : startsRightToLeft
            return (rightAligned == (self == .natural)) ? 1 : 0
        }
    }
}

public enum LoomTextTruncation: UInt8, Hashable {
    case end
    case middle
    case start
}

public enum LoomTextLineMode: UInt8, Hashable {
    case standard
    case compact
    case textView
    case singleLine
}

public struct LoomTextRequest: Hashable {
    public var text: LoomParsedSpans
    public var font: FontSpec
    public var color: ColorRef?
    public var maxWidth: CGFloat
    public var lineLimit: Int
    public var alignment: LoomTextAlignment
    public var truncation: LoomTextTruncation
    public var lineMode: LoomTextLineMode = .standard
    public var alignsToSystemBaseline = true
    public var wrapsBeforeTruncating = false
    public var pixelScale: CGFloat?

    public init(text: LoomParsedSpans, font: FontSpec, color: ColorRef? = nil, maxWidth: CGFloat = .greatestFiniteMagnitude,
                lineLimit: Int = 0, alignment: LoomTextAlignment = .natural, truncation: LoomTextTruncation = .end) {
        self.text = text
        self.font = font
        self.color = color
        self.maxWidth = maxWidth
        self.lineLimit = max(0, lineLimit)
        self.alignment = alignment
        self.truncation = truncation
    }

    public init(_ text: LoomRichText, font: FontSpec, color: ColorRef? = nil, maxWidth: CGFloat = .greatestFiniteMagnitude,
                lineLimit: Int = 0, alignment: LoomTextAlignment = .natural, truncation: LoomTextTruncation = .end) {
        self.init(text: text.runs.isEmpty ? LoomParsedSpans(plain: text.string) : LoomParsedSpans(text), font: font, color: color,
                  maxWidth: maxWidth, lineLimit: lineLimit, alignment: alignment, truncation: truncation)
    }

    public init(_ text: String, font: FontSpec, color: ColorRef? = nil, maxWidth: CGFloat = .greatestFiniteMagnitude,
                lineLimit: Int = 0, alignment: LoomTextAlignment = .natural, truncation: LoomTextTruncation = .end) {
        self.init(text: LoomParsedSpans(plain: text), font: font, color: color, maxWidth: maxWidth, lineLimit: lineLimit,
                  alignment: alignment, truncation: truncation)
    }
}

public struct LoomTextLine: Equatable {
    public let range: NSRange
    public let origin: CGPoint
    public let width: CGFloat
    public let rightToLeft: Bool
    public let glyphCount: Int

    public init(range: NSRange, origin: CGPoint, width: CGFloat, rightToLeft: Bool, glyphCount: Int) {
        self.range = range
        self.origin = origin
        self.width = width
        self.rightToLeft = rightToLeft
        self.glyphCount = glyphCount
    }
}

public protocol LoomTextPalette {
    var identity: Int { get }
}

public protocol LoomTextLayout: AnyObject {
    var size: CGSize { get }
    var lineHeight: CGFloat { get }
    var lineGeometry: [LoomTextLine] { get }
    var truncated: Bool { get }
    func characterIndex(at point: CGPoint) -> Int?
    func offset(ofCharacter index: Int) -> CGPoint?
}

public protocol LoomTextBackend: AnyObject {
    func layout(_ request: LoomTextRequest, palette: LoomTextPalette) -> LoomTextLayout?
    func lineHeight(_ font: FontSpec, palette: LoomTextPalette) -> CGFloat
    func width(_ text: String, font: FontSpec, trailingWhitespace: Bool, palette: LoomTextPalette) -> CGFloat
}
