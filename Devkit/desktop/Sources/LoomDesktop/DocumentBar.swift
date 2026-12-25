#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomLayoutPlans
import LoomRenderer
import LoomUI

struct DocumentBar {
    struct Action {
        let button: LoomBarButtonSpec
        let event: String
        var arguments: [Value] = []
        var weight = "regular"
        var loading = false

        var runs: Bool { button.enabled && !button.hidden && !loading }
    }

    static let height = ContainerLayout.metric("bar"), inset = ContainerLayout.metric("top"), gap: CGFloat = 10, margin: CGFloat = 12, button: CGFloat = 40, padding: CGFloat = 20
    static let section = "navigation.section."
    static let source = #"""
    meta background = "clear"
    state bar = nil
    state center = 0
    state trailing = 0
    state trailingWidth = 0
    state blurEnabled = false
    state barLeading = 0
    state edge = nil
    state sides = [0, 0]
    state titles = nil
    state label = ""
    state section = 0
    state place = 0

    ZStack(alignment: .topLeading) {
        if edge != nil { Rect().gradient(colors: edge, stops: [0.82, 1], angle: 90).fillWidth().fillHeight().pressOpacity(1).accessibility(role: "none").onTap {} }
        ZStack(alignment: .center) {
            if titles != nil {
                Segments(titles: titles, selected: section, position: place, compact: true, fit: true).onChange { emit("navigationAction", "navigation.section." + newValue) }
                    .accessibility(label, role: "tabGroup").id("navigation.sections")
            } else {
                Text(bar.title ?? "").font(size: 14, weight: .medium).color(.text).lineLimit(1).textAlign(.center).id("navigation.title")
            }
        }.padding(leading: sides[0], trailing: sides[1]).fillWidth().fillHeight()
        HStack(spacing: 10, alignment: .center) {
            if bar.back != nil {
                ZStack(alignment: .center) {
                    Path(env.rtl ? "M0 0L8 8L0 16" : "M8 0L0 8L8 16").frame(width: 8, height: 16).border(.text, width: 1.6).lineCap("round")
                }.frame(width: 40, height: 40).glass(radius: 20, interactive: true).onTap { emit("navigationBack") }.accessibility(bar.back.label, role: "button").id("navigation.back")
            }
            Spacer()
            for a in bar.actions ?? [] key a.id {
                ZStack(alignment: .center) {
                    if a.image != "" { Image(a.image) }
                    else { Text(a.title).font(size: 14, weight: a.weight).color(.text).lineLimit(1).opacity(a.loading ? 0 : 1).padding(h: 20) }
                    if a.loading { InfiniteProgress(nil, lineWidth: 2).color(.text).frame(width: 18, height: 18) }
                }.frame(minWidth: 40, height: 40).glass(radius: 20, interactive: true).opacity(a.enabled ? 1 : 0.5).disabled(!a.enabled)
                    .onPress { if pressed && a.menu { emit("navigationAction", a.id) } }.onTap { if !a.menu { emit("navigationAction", a.id) } }.onAccessibilityPress { emit("navigationAction", a.id) }
                    .accessibility(a.label, role: "button").id("navigation.action." + a.id)
            }
        }.padding(h: 12).fillWidth().fillHeight()
    }.fillWidth().fillHeight()
    """#

    private(set) var actions: [Action] = []
    private var doneTitle: String?

    static func isDeclared(by content: Screen) -> Bool { DocumentSections.isDeclared(by: content) || ["done", "rightButton", "barButtons", "search"].contains { content.meta($0)?.asString != nil } }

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

    func values(for page: Screen) -> [Value] {
        actions.filter { !$0.button.hidden }.map { action in
            var title = "", image = ""
            switch action.button.kind {
            case let .text(key): title = page.localized(key)
            case let .image(name): image = name
            }
            return .record(["id": .string(action.button.id), "title": .string(title), "image": .string(image), "label": .string(action.button.label.map(page.localized) ?? title),
                            "enabled": .bool(action.button.enabled && !action.loading), "loading": .bool(action.loading), "menu": .bool(action.button.menu), "weight": .string(action.weight)])
        }
    }

    func sides(of page: Screen, titles: [String]?, back: Bool, in room: CGFloat) -> Value {
        func width(_ title: String, _ weight: String, _ size: CGFloat = 14) -> CGFloat {
            page.type.oneLine(title, page.type.palette.face(FontSpec(size: size, weight: weight))).size.width.rounded(.up)
        }
        let leading = Self.margin + (back ? Self.button + Self.gap : 0)
        let segments = titles.flatMap { LoomSegmentsGeometry.contentSize(labelWidths: $0.map { width($0, "medium", 13) }, fits: true, compact: true, maxWidth: .infinity)?.width }
        let title = segments ?? width(page.localized(page.document.title), "medium")
        let trailing = values(for: page).compactMap(\.fields).reduce(Self.margin) { sum, action in
            let text = action["title"]?.asString ?? ""
            return sum + (text.isEmpty ? Self.button : width(text, action["weight"]?.asString ?? "regular") + 2 * Self.padding) + Self.gap
        }
        let x = max(leading, min((room - title) / 2, room - trailing - title))
        return .list([.double(Double(x)), .double(Double(max(trailing, room - x - title)))])
    }
}
#endif
