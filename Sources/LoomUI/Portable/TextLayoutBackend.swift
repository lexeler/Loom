import Foundation
import LoomCore

public protocol LoomLayoutText: LoomParagraphText, Equatable {
    init(input: NSAttributedString)
    static func markdown(_ text: String, font: LoomFont, boldFont: LoomFont, color: LoomColor, linkColor: LoomColor) -> Self
    var string: String { get }
    var size: CGSize { get }
    var line: LoomShapedLine { get }
    func layout(width: CGFloat, lineLimit: Int?, alignment: LoomTextAlignment, truncation: LoomLineTruncation) -> LoomHostTextLayout?
    func singleLine(maxWidth: CGFloat) -> LoomHostTextLayout?
    func extractingLinks() -> (label: Self, links: [(range: NSRange, target: String)], values: [Any])
}

public protocol LoomLayoutBackend {
    associatedtype Label: LoomLayoutText
    static func line(_ text: String, font: LoomFont?, ink: LoomColor?, kern: CGFloat?, fromContext: Bool) -> LoomShapedLine
    static func fittedLine(_ text: String, font: LoomFont, ink: LoomColor?, kern: CGFloat?, width: CGFloat) -> LoomShapedLine
}

public protocol LoomLaidOutText {
    var lines: [LoomShapedLine] { get }
    var origins: [CGPoint] { get }
    var size: CGSize { get }
    var lineHeight: CGFloat { get }
    var links: [(range: NSRange, target: String)] { get }
    var quoteFrames: [CGRect] { get }
}

public extension LoomLaidOutText {
    var lineRanges: [NSRange] { lines.map { $0.characterRange } }

    func glyphRects(for range: NSRange) -> [CGRect] {
        zip(lines, origins).flatMap { line, origin -> [CGRect] in
            let part = NSIntersectionRange(range, line.characterRange), metrics = line.metrics
            guard part.length > 0 else { return [] }
            return line.visualSpans(part).map {
                CGRect(x: origin.x + $0.lowerBound, y: origin.y - metrics.ascent, width: $0.upperBound - $0.lowerBound, height: metrics.ascent + metrics.descent)
            }
        }
    }
}

extension LoomHostTextLayout: LoomLaidOutText {
    public var quoteFrames: [CGRect] { quotes.map(\.frame) }
}

extension TextBox: LoomLaidOutText {
    var quoteFrames: [CGRect] { quotes.map(\.frame) }
}

protocol TextSystemStyle {
    init(font: LoomFont)
    var font: LoomFont? { get }
    var plain: Bool { get }
    var truncationToken: LoomShapedLine { get }
    mutating func apply(_ key: TextKey, font: LoomFont)
    mutating func setInk(_ index: Int?, color: LoomColor?)
}

protocol TextSystemBackend: LoomLayoutBackend {
    associatedtype Style: TextSystemStyle
    static func truncation(_ key: UInt8) -> LoomLineTruncation
    static func truncated(_ line: LoomShapedLine, width: CGFloat, _ key: UInt8, token: LoomShapedLine) -> LoomShapedLine?
    static func wordRange(_ text: String, at index: Int) -> NSRange
}

extension LoomCoreTextBackend.Style: TextSystemStyle {}
extension LoomCoreTextBackend.Label: LoomLayoutText {}
extension LoomCoreTextBackend: TextSystemBackend {}
