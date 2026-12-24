import LoomCore

enum ConstantUse {
    case pattern, animation, animationCurve, keyframeCurve, fontWeight, textAlignment

    private static let timings = ["linear", "easeIn", "easeOut", "easeInOut", "default"]
    private static let springs = ["spring", "smooth", "bouncy", "snappy", "interactive"]
    private static let otherNames = [
        "left": "leading", "right": "trailing",
        "300": "light", "400": "regular", "500": "medium", "600": "semibold", "700": "bold", "800": "heavy", "900": "black",
    ]

    var names: [String] {
        switch self {
        case .pattern: return []
        case .animation, .animationCurve: return ConstantUse.timings + ConstantUse.springs
        case .keyframeCurve: return ConstantUse.timings
        case .fontWeight: return ["ultraLight", "thin", "light", "regular", "medium", "semibold", "bold", "heavy", "black"]
        case .textAlignment: return ["leading", "center", "trailing", "natural"]
        }
    }

    func accepts(_ text: String) -> Bool {
        switch self {
        case .pattern: return LoomRegex.problem(in: text) == nil
        case .animation: return text == "none" || Double(text) != nil || LoomCurve.parse(.string(text)).1 != nil
        case .animationCurve: return Double(text) != nil || LoomCurve.parse(.string(text)).1 != nil
        case .keyframeCurve: return LoomTiming.parse(.string(text)) != nil
        case .fontWeight: return text == "regular" || LoomFontWeight(named: text).rawValue != LoomFontWeight.regular.rawValue
        case .textAlignment: return text == "natural" || Align.named(text) != nil
        }
    }

    func problem(in text: String) -> String? {
        guard !text.isEmpty, !accepts(text) else { return nil }
        switch self {
        case .pattern: return LoomRegex.problem(in: text).map { "can't read this pattern and always returns nil: \($0)" }
        case .animation: return "doesn't know the curve \"\(text)\", so nothing animates\(advice(for: text))"
        case .animationCurve: return "doesn't know the curve \"\(text)\" and runs with \"default\"\(advice(for: text))"
        case .keyframeCurve: return "doesn't know the curve \"\(text)\" and runs with \"linear\"\(advice(for: text))"
        case .fontWeight where text == "italic": return "doesn't know the weight \"italic\" and shows regular text; write Text { Span(text).italic() }"
        case .fontWeight: return "doesn't know the weight \"\(text)\" and shows regular text\(advice(for: text))"
        case .textAlignment: return "doesn't know the alignment \"\(text)\" and aligns to the leading edge\(advice(for: text))"
        }
    }

    private func advice(for text: String) -> String {
        if let other = ConstantUse.otherNames[text], names.contains(other) { return " (did you mean \(other)?)" }
        let lowered = text.lowercased()
        let near = names.map { (name: $0, distance: Codegen.editDistance(lowered, $0.lowercased())) }.min { $0.distance < $1.distance }
        if let near, near.distance <= max(2, lowered.count / 3), near.distance < near.name.count { return " (did you mean \(near.name)?)" }
        return "; it knows " + names.joined(separator: ", ")
    }
}

extension Codegen {
    static let constantUses: [PropKey: ConstantUse] = [.fontWeight: .fontWeight, .textAlign: .textAlignment, .animation: .animation, .colorAnimation: .animation]

    static func curveUse(_ key: PropKey, _ label: String) -> ConstantUse? {
        switch key {
        case .animation, .colorAnimation: return label == "curve" || label == "value" ? .animationCurve : nil
        case .keyframes: return label == "curve" || (label.hasSuffix("Curve") && label != "maskCurve") ? .keyframeCurve : nil
        default: return nil
        }
    }

    static func patternUse(_ fn: Builtin, _ index: Int) -> ConstantUse? {
        switch fn {
        case .regexMatches, .regexExtract, .regexFindAll: return index == 1 ? .pattern : nil
        default: return nil
        }
    }

    mutating func lintConstant(_ use: ConstantUse?, _ e: ExprAST, of subject: @autoclosure () -> String, scope: Scope, loc: Location) {
        guard collectsWarnings, let use else { return }
        for text in Codegen.constantTexts(e) {
            guard let problem = use.problem(in: text) else { continue }
            reportLostInput("\(subject()) \(problem)", at: loc, scope: scope, strict: false)
        }
    }

    private static func constantTexts(_ e: ExprAST) -> [String] {
        valueLeaves(e).flatMap { leaf -> [String] in
            switch leaf {
            case let .literal(.string(text)): return [text]
            case let .literal(.int(number)): return [String(number)]
            case let .enumCase(name, _): return [name]
            default: return []
            }
        }
    }
}
