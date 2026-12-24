import CLoomHost
import Foundation
import LoomCore

final class PageSections {
    let screens: [Screen?]
    private(set) var spec: LoomSectionsSpec?
    private var shown: Int?
    private unowned let content: Screen

    init?(of content: Screen, open: (String, [String: Value]) throws -> Screen) {
        guard Self.isDeclared(by: content), let list = content.meta("sectionScreens")?.asList, !list.isEmpty else { return nil }
        self.content = content
        screens = list.map { item in
            guard let fields = item.fields, let name = fields["screen"]?.asString else { return nil }
            do { return try open(name, fields) } catch {
                Log.warn("\(error)")
                return nil
            }
        }
        for screen in screens.compactMap({ $0 }) { screen.paintsBackground = false }
    }

    static func isDeclared(by content: Screen) -> Bool { content.meta("sections")?.asString != nil }

    var selected: Int { min(spec?.selected ?? 0, screens.count - 1) }
    var screen: Screen? { screens[selected] }

    private func slot(_ key: String) -> Value? { content.meta(key)?.asString.flatMap { content.runtime.value(of: $0) } }

    var allowsPaging: Bool { slot("sectionsPaging")?.isTruthy ?? true }
    private var bottom: CGFloat { max(0, slot("sectionsBottom")?.asDouble.map { CGFloat($0) } ?? 0) }

    func screen(of id: String) -> Screen? { screens.indices.first { Self.id($0) == id }.flatMap { screens[$0] } }

    private static func id(_ index: Int) -> String { "section.\(index)" }

    func update() { spec = LoomSectionsSpec.parse(slot("sections")) ?? spec }

    func select(_ index: Int) {
        guard let name = content.meta("sections")?.asString, spec != nil, screens.indices.contains(index), index != selected else { return }
        content.runtime.set(name, LoomSectionsSpec.selecting(index, in: content.runtime.value(of: name)))
        update()
        content.send("section", [.int(index)])
        loom_host_redraw()
    }

    func selectNext() -> Bool {
        guard spec != nil else { return false }
        select((selected + 1) % screens.count)
        return true
    }

    func reportShown() {
        guard spec != nil, shown != selected else { return }
        leave()
        shown = selected
        screen?.send("appear")
    }

    func leave() {
        shown.flatMap { screens[$0] }?.send("disappear")
        shown = nil
    }

    func look(in size: CGSize, scale: Double, time: Double) -> (value: Value, scrolled: Bool)? {
        guard let spec else { return nil }
        let height = max(0, size.height - bottom)
        var scrolled = false
        let pages: [Value] = screens.indices.map { index in
            let list = screens[index]?.fitList(in: CGSize(width: size.width, height: height), inset: PageBar.inset, scale: scale, time: time).list
            let top = list == nil ? min(PageBar.height, height) : 0
            if index == selected { scrolled = list.map { $0.scrollOffset.y > 0 } == true }
            return .record(["id": .string(Self.id(index)), "top": .double(Double(top)), "room": .double(Double(height - top))])
        }
        return (.record(["pages": .list(pages), "titles": .list(titles.map(Value.string)), "label": .string(spec.label.map(content.localized) ?? ""),
                         "height": .double(Double(height)), "turns": .bool(allowsPaging)]), scrolled)
    }

    var titles: [String] { spec?.titles.map(content.localized) ?? [] }
}
