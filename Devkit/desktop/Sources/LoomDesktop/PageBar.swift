import Foundation
import LoomCore
import LoomLayoutPlans

struct PageBar {
    struct Action {
        let button: LoomBarButtonSpec
        let event: String
        var arguments: [Value] = []
        var weight = "regular"
        var loading = false

        var isShown: Bool { !button.hidden }
        var runs: Bool { button.enabled && !button.hidden && !loading }
    }

    private static let plans = LoomLayoutPlan(document: LoomPlans.chrome, reusesResults: true)
    private static let metrics = plans.evaluate("metrics", [])
    static let height = metrics.dimension("bar")
    static let inset = metrics.dimension("top")
    static let motion = Double(metrics.dimension("motion"))
    static let button: CGFloat = 40
    static let gap: CGFloat = 10
    static let margin: CGFloat = 12
    static let padding: CGFloat = 20

    private(set) var actions: [Action] = []
    private var doneTitle: String?

    static func isDeclared(by content: Screen) -> Bool { PageSections.isDeclared(by: content) || ["done", "rightButton", "barButtons", "search"].contains { content.meta($0)?.asString != nil } }

    private static func slot(_ key: String, of content: Screen) -> Value? { content.meta(key)?.asString.flatMap { content.runtime.value(of: $0) } }

    mutating func update(from content: Screen) {
        if content.meta("barButtons")?.asString != nil {
            let weight = content.meta("barButtonsTextStyle")?.asString == "navigation" ? "medium" : "regular"
            actions = LoomBarButtonSpec.parse(Self.slot("barButtons", of: content)).map { Action(button: $0, event: "barButton", arguments: [.string($0.id)], weight: weight) }
        } else if let done = done(of: content) {
            actions = [done]
        } else {
            let right = Self.slot("rightButton", of: content)?.fields
            actions = right?["image"]?.asString.map { image in
                [Action(button: LoomBarButtonSpec(id: "rightButton", kind: .image(image), label: right?["label"]?.asString, hidden: right?["hidden"]?.isTruthy == true), event: "rightButton")]
            } ?? []
        }
    }

    mutating func done(of content: Screen) -> Action? {
        guard let key = content.meta("done")?.asString else { return nil }
        let state = Self.slot("doneState", of: content)?.fields ?? [:], hidden = state["hidden"]?.isTruthy == true, loading = !hidden && state["loading"]?.isTruthy == true
        if !hidden, !loading { doneTitle = state["title"]?.asString }
        let enabled = (Self.slot("doneEnabled", of: content) ?? state["enabled"])?.isTruthy ?? true
        return Action(button: LoomBarButtonSpec(id: "done", kind: .text(doneTitle ?? key), hidden: hidden, enabled: enabled), event: "done", weight: "medium", loading: loading)
    }

    func content(of page: Screen, sections: [String]? = nil, back: Bool, in room: CGFloat, width: (String, CGFloat, String) -> CGFloat) -> [String: Value] {
        let title = sections == nil ? page.localized(page.document.title) : "", leading = Self.margin + (back ? Self.button + Self.gap : 0)
        var trailing = Self.margin
        let shown: [Value] = actions.filter(\.isShown).map { action in
            var title = "", image = ""
            switch action.button.kind {
            case let .text(key): title = page.localized(key)
            case let .image(name): image = name
            }
            trailing += (title.isEmpty ? Self.button : width(title, 14, action.weight) + 2 * Self.padding) + Self.gap
            return .record(["id": .string(action.button.id), "title": .string(title), "image": .string(image), "label": .string(action.button.label.map(page.localized) ?? title),
                            "enabled": .bool(action.button.enabled && !action.loading), "loading": .bool(action.loading), "menu": .bool(action.button.menu), "weight": .string(action.weight)])
        }
        let bar = Self.plans.evaluate("navigationBar", [.bool(back), .string("back"), .string("Back"), .bool(false), .string(title), .string(""), .list(shown)])
        let length = sections.map { LoomSegmentsGeometry.contentSize(labelWidths: $0.map { width($0, 13, "medium") }, fits: true, compact: true, maxWidth: .infinity)?.width ?? 0 } ?? width(title, 14, "medium")
        let x = max(leading, min((room - length) / 2, room - trailing - length))
        return ["bar": .record(bar), "leading": .double(Double(x)), "trailing": .double(Double(max(trailing, room - x - length)))]
    }
}
