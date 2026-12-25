#if LOOM_PORTABLE
import CLoomHost
import Foundation
import LoomCore
import LoomNavigation
import LoomRenderer
import LoomUI

final class DocumentSections {
    final class Section {
        let pane = LoomHostView(frame: .zero)
        let document: LoomView
        let screen: Screen

        init(_ screen: Screen) {
            self.screen = screen
            screen.paintsBackground = false
            document = .hosting(screen)
            pane.addSubview(document)
        }
    }

    let sections: [Section?]
    private(set) var spec: LoomSectionsSpec?
    private var shown: Int?
    private var opened: Set<Int> = []
    private var isStarted = false
    private var mounted = 0
    private let backdrop = LoomHostView(frame: .zero)
    private let host: LoomSections
    private unowned let page: DocumentPage
    private var content: Screen { page.screen }

    init?(_ page: DocumentPage) {
        guard Self.isDeclared(by: page.screen), let list = page.screen.meta("sectionScreens")?.asList else { return nil }
        self.page = page
        sections = list.map { item in
            guard let fields = item.fields, let name = fields["screen"]?.asString else { return nil }
            do { return try Section(Documents.sibling(name, state: fields, of: page.screen)) } catch {
                Log.warn("\(error)")
                return nil
            }
        }
        host = LoomSections(frame: .zero, count: 1)
        update()
        backdrop.isHidden = true
        backdrop.masksToBounds = true
        backdrop.addSubview(host.view)
        page.room.addSubview(backdrop)
        for section in sections.compactMap({ $0 }) {
            section.document.acceptsFocus = page.hasKeys
            page.wire(section.screen, in: section.document)
        }
        host.canPage = { [weak self] point in self?.canPage(at: point) == true }
        host.onSelect = { [weak self] in self?.select($0) }
        host.onPosition = { [weak self] position, _ in self?.page.barView?.runtime.set("place", .double(Double(position))) }
    }

    static func isDeclared(by content: Screen) -> Bool { content.meta("sections")?.asString != nil && content.meta("sectionScreens")?.asList?.isEmpty == false }

    var screens: [Screen] { sections.compactMap { $0?.screen } }
    var selected: Int { min(spec?.selected ?? 0, sections.count - 1) }
    var section: Section? { spec == nil ? nil : sections[selected] }
    var titles: [String] { spec?.titles.map(content.localized) ?? [] }
    private var shownCount: Int { min(sections.count, spec?.titles.count ?? 0) }
    private var allowsPaging: Bool { slot("sectionsPaging")?.isTruthy ?? true }
    private var bottom: CGFloat { max(0, slot("sectionsBottom")?.asDouble.map { CGFloat($0) } ?? 0) }

    private func slot(_ key: String) -> Value? { content.meta(key)?.asString.flatMap { content.runtime.value(of: $0) } }

    private func canPage(at point: CGPoint) -> Bool {
        guard allowsPaging, Desktop.window(of: content).documents?.top === page, let window = host.view.window else { return false }
        let spot = host.view.convert(point, to: nil)
        return !LoomSwipeTracker.isConsumed(at: spot, startingAt: window.contentView?.hitTest(spot), parent: \.superview)
    }

    private func update() { spec = LoomSectionsSpec.parse(slot("sections")) ?? spec }

    func select(_ index: Int) {
        guard let name = content.meta("sections")?.asString, (0..<shownCount).contains(index), index != selected else { return }
        content.runtime.set(name, LoomSectionsSpec.selecting(index, in: content.runtime.value(of: name)))
        update()
        content.send("section", [.int(index)])
        loom_host_redraw()
    }

    func selectNext() -> Bool {
        guard spec != nil else { return false }
        select((selected + 1) % shownCount)
        return true
    }

    private func reportShown() {
        if !isStarted {
            isStarted = true
            content.send("appear")
            update()
        }
        guard spec != nil, shown != selected else { return }
        hide()
        shown = selected
        section?.screen.send(opened.insert(selected).inserted ? "appear" : "reappear")
        Desktop.window(of: content).documents?.followKeys()
    }

    private func hide() {
        let screen = shown.flatMap { sections[$0]?.screen }
        shown = nil
        screen?.unfocus()
        screen?.send("disappear")
    }

    func remove() { backdrop.removeFromSuperview() }

    func leave() {
        hide()
        if isStarted { content.send("disappear") }
        isStarted = false
    }

    func arrange(in size: CGSize, scale: Double, time: Double) -> Element? {
        update()
        reportShown()
        guard spec != nil else { return nil }
        backdrop.isHidden = false
        backdrop.background = page.host.backdorColor
        backdrop.frame = CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - bottom))
        if host.view.frame != backdrop.bounds { host.view.frame = backdrop.bounds }
        if mounted != shownCount {
            mounted = shownCount
            host.reset(count: shownCount, selected: selected)
            for index in 0..<shownCount { host.setContent(sections[index]?.pane, at: index) }
        }
        host.select(selected, animated: page.isPlaced && !content.reducesMotion && !PressFades.areInstant)
        var list: Element?
        for index in 0..<shownCount where host.isAttached(index) {
            guard let section = sections[index] else { continue }
            let found = page.place(section.document, in: backdrop.bounds.size, scale: scale, time: time)
            if index == selected { list = found }
        }
        return list
    }
}
#endif
