import Foundation
import LoomGeometry

public enum LoomTextShapers {
    private static let lock = NSLock()
    private static let estimated = LoomEstimatedTextShaper()
    private static var installed: LoomTextShaper?

    public static var current: LoomTextShaper {
        get { lock.withLock { installed } ?? estimated }
        set { lock.withLock { installed = newValue } }
    }

    public static func reset() { lock.withLock { installed = nil } }
}

public final class LoomEstimatedTextShaper: LoomTextShaper {
    public init() {}

    public func clusters(of text: String, style: LoomClusterStyle) -> [LoomGlyphCluster] {
        var location = 0
        return text.map { character in
            let range = NSRange(location: location, length: character.utf16.count)
            location += range.length
            return LoomGlyphCluster(range: range, advance: Self.advance(character, font: style.font) + style.kern, rightToLeft: Self.isRightToLeft(character))
        }
    }

    private static func advance(_ character: Character, font: LoomFont) -> CGFloat {
        guard let scalar = character.unicodeScalars.first, !character.isNewline else { return 0 }
        if scalar.properties.isDefaultIgnorableCodePoint, character.unicodeScalars.allSatisfy(\.properties.isDefaultIgnorableCodePoint) { return 0 }
        if scalar.properties.isEmojiPresentation || isWide(scalar.value) { return font.pointSize }
        if font.isMonospaced { return font.pointSize * 0.62 }
        if character.isWhitespace { return font.pointSize * 0.28 }
        if character.isUppercase { return font.pointSize * 0.68 }
        return font.pointSize * ("ijlt.,:;'|!".contains(character) ? 0.29 : 0.56)
    }

    private static func isWide(_ scalar: UInt32) -> Bool {
        (0x1100...0x115F).contains(scalar) || (0x2E80...0xA4CF).contains(scalar) || (0xAC00...0xD7A3).contains(scalar)
            || (0xF900...0xFAFF).contains(scalar) || (0xFF00...0xFF60).contains(scalar) || (0x20000...0x3FFFD).contains(scalar)
    }

    private static func isRightToLeft(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        return (0x0590...0x08FF).contains(scalar) || (0xFB1D...0xFDFF).contains(scalar) || (0xFE70...0xFEFF).contains(scalar)
    }
}

public struct LoomStackedLines {
    public let lines: [LoomClusterLine]
    public let origins: [CGPoint]
    public let size: CGSize
    public let lineHeight: CGFloat
    public let truncated: Bool

    public init?(_ text: LoomClusterText, maxWidth: CGFloat, alignment: LoomTextAlignment = .leading, lineLimit: Int? = nil,
                 truncation: LoomTextTruncation = .end, mode: LoomTextLineMode = .standard) {
        guard text.length > 0, maxWidth.isFinite, maxWidth > 0, let font = text.firstFont else { return nil }
        let breaker = text.breaker()
        let height = floor(font.ascender - font.descender)
        let spacing = LoomTextBaseline.spacing(lineHeight: height)
        var lines: [LoomClusterLine] = []
        var truncated = false
        var start = 0
        func ellipsis(at index: Int) -> LoomClusterLine {
            var range = NSRange()
            let style = text.style(at: index, effectiveRange: &range)
            return text.mark("…", font: mode == .standard ? font : style?.font ?? font, color: style?.color ?? .black)
        }
        while start < text.length {
            if mode == .singleLine {
                let line = breaker.rest(at: 0)
                truncated = line.metrics.inkWidth > maxWidth
                lines.append(truncated ? line.cut(to: maxWidth, truncation: truncation, mark: ellipsis(at: 0)) : line)
                break
            }
            let count = max(1, breaker.suggestedCount(at: start, width: maxWidth))
            if lines.count + 1 == lineLimit {
                let last = breaker.lastLine(at: start, count: count, width: maxWidth, truncation: truncation) {
                    ellipsis(at: min(text.length - 1, breaker.clusterEnd(at: start, width: maxWidth)))
                }
                lines.append(last.line)
                truncated = last.line !== last.source
                break
            }
            lines.append(breaker.line(at: start, count: count))
            start += count
        }
        var width = lines.reduce(0) { max($0, ceil($1.metrics.inkWidth)) }
        if mode != .singleLine, width > 0 {
            width = breaker.size(width, width: maxWidth, keeping: lines.filter { $0.cut == nil }.map { line in
                (line.characterRange, 0, breaker.widths(keeping: [line.characterRange], at: maxWidth).map { min(maxWidth, ceil($0.lowerBound)) })
            })
        }
        self.lines = lines
        self.truncated = truncated
        lineHeight = height
        size = CGSize(width: width, height: CGFloat(lines.count) * (height + spacing))
        origins = lines.enumerated().map { index, line in
            CGPoint(x: line.pen(flush: alignment.flush(startsRightToLeft: line.startsRightToLeft), width: width), y: CGFloat(index) * (height + spacing) + height - spacing * 2)
        }
    }
}
