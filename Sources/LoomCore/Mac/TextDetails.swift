#if canImport(AppKit) && canImport(CoreText)
import Foundation

struct TextDetails {
    enum Query { case clusters, lines, ink, font }

    struct Question: Hashable {
        let query: Query
        let source: KConstant
        let font: KConstant
        let extent: KConstant
        let lineLimit: KConstant
        let style: LoomTextMeasure.StyleKey?

        init?(_ query: Query, _ source: Value = .null, font: Value, extent: Value? = nil, lineLimit: Value? = nil, fonts: LoomTextFontProvider? = nil) {
            guard TextDetails.keeps(source) else { return nil }
            self.query = query
            self.source = KConstant(value: source)
            self.font = KConstant(value: font)
            self.extent = KConstant(value: extent ?? .null)
            self.lineLimit = KConstant(value: lineLimit ?? .null)
            style = LoomTextMeasure.namedStyle(source, font: font, fonts: fonts)
        }
    }

    static let capacity = 1024
    static let recordLimit = 4096
    static let answerLimit = 256
    static let spanLimit = 32
    static let byteLimit = 1024

    private(set) var recent: [Question: Value] = [:]
    private(set) var earlier: [Question: Value] = [:]
    private(set) var records = 0

    static func keeps(_ source: Value) -> Bool {
        switch source {
        case .null, .bool, .int, .double: return true
        case let .string(text): return text.utf8.count <= byteLimit
        case let .list(spans): return spans.count <= spanLimit && spans.reduce(0) { $0 + LoomSpans.text($1).utf8.count } <= byteLimit
        default: return false
        }
    }

    mutating func answer(to question: Question) -> Value? {
        if let known = recent[question] { return known }
        guard let known = earlier[question] else { return nil }
        keep(known, for: question)
        return known
    }

    mutating func keep(_ answer: Value, for question: Question) {
        let count = answer.asList?.count ?? 1
        guard count <= Self.answerLimit else { return }
        if recent.count >= Self.capacity || records + count > Self.recordLimit { (earlier, recent, records) = (recent, [:], 0) }
        if recent.updateValue(answer, forKey: question) == nil { records += count }
    }
}

extension LoomTextMeasure {
    static var details = TextDetails()

    static func namedStyle(_ source: Value, font: Value, fonts: LoomTextFontProvider?) -> StyleKey? {
        guard case let .list(spans) = source else { return styleKey(font, fonts: fonts) }
        return spanStyleIdentity(spans, base: font, fonts: fonts)
    }

    private static func remembered(_ question: TextDetails.Question?, _ measure: () -> Value) -> Value {
        guard let question else { return measure() }
        lock.lock()
        let known = details.answer(to: question)
        let resolvedRevision = revision
        lock.unlock()
        if let known { return known }
        let answer = measure()
        lock.lock()
        if revision == resolvedRevision { details.keep(answer, for: question) }
        lock.unlock()
        return answer
    }

    public static func clusterValues(_ source: Value, font: Value, maxWidth: Value?, lineLimit: Value?, fonts: LoomTextFontProvider? = nil) -> Value {
        remembered(TextDetails.Question(.clusters, source, font: font, extent: maxWidth, lineLimit: lineLimit, fonts: fonts)) {
            measuredClusters(source, font: font, maxWidth: maxWidth, lineLimit: lineLimit, fonts: fonts)
        }
    }

    static func lineValues(_ source: Value, font: Value, maxWidth: Value?) -> Value {
        remembered(TextDetails.Question(.lines, source, font: font, extent: maxWidth)) { measuredLines(source, font: font, maxWidth: maxWidth) }
    }

    static func ink(_ text: String, font: Value, scale: Value) -> Value {
        remembered(TextDetails.Question(.ink, .string(text), font: font, extent: scale)) { measuredInk(text, font: font, scale: scale) }
    }

    static func fontMetrics(_ font: Value) -> Value {
        remembered(TextDetails.Question(.font, font: font)) { measuredMetrics(font) }
    }
}
#endif
