import Foundation

public final class LoomMeasuredTexts {
    struct Question: Hashable {
        let name: String
        let source: KConstant
        let font: KConstant
        let width: CGFloat
        let lineLimit: Int?

        init?(_ name: String, _ args: [Value]) {
            guard let source = args.first, LoomMeasuredTexts.keeps(source) else { return nil }
            self.name = name
            self.source = KConstant(value: source)
            font = KConstant(value: args.count > 1 ? args[1] : .null)
            width = LoomTextMeasure.width(args.count > 2 ? args[2] : nil)
            lineLimit = LoomTextMeasure.lineLimit(args.count > 3 ? args[3] : nil)
        }
    }

    static let capacity = 512
    static let spanLimit = 32
    static let byteLimit = 4096

    private(set) var recent: [Question: Value] = [:]
    private(set) var earlier: [Question: Value] = [:]
    private var revision = 0

    public init() {}

    public func current(_ revision: Int) -> LoomMeasuredTexts {
        if revision != self.revision {
            self.revision = revision
            recent = [:]
            earlier = [:]
        }
        return self
    }

    static func keeps(_ source: Value) -> Bool {
        switch source {
        case let .string(text):
            return text.utf8.count <= byteLimit
        case let .list(spans):
            guard spans.count <= spanLimit else { return false }
            var bytes = 0
            for span in spans {
                guard case let .record(record) = span, record["image"] == nil, record["emoji"] == nil else { return false }
                bytes += record["text"]?.asString?.utf8.count ?? 0
            }
            return bytes <= byteLimit
        default:
            return false
        }
    }

    func answer(to question: Question, _ measure: () -> Value?) -> Value? {
        if let known = recent[question] { return known }
        guard let answer = earlier[question] ?? measure() else { return nil }
        if recent.count >= Self.capacity {
            earlier = recent
            recent = [:]
        }
        recent[question] = answer
        return answer
    }
}
