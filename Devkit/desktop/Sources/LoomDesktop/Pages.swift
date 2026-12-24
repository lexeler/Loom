import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
@_spi(LoomDesktop) import LoomNavigation

final class Page {
    private enum Motion {
        case rest, opens
        case starts(LoomPageTurn)
        case turns(LoomPageTurn, since: Double)
        case held(LoomPageTurn.Frame)
    }

    private static let chrome = Result { try LoomCompiler.compile(source) }
    private static let source = #"""
    meta background = "clear"
    state focuses = true
    state page = nil
    state section = 0
    state place = 0
    state query = ""

    on fieldKey(name, id, send, modifiers) { emit("key", name, modifiers) }

    ZStack(alignment: .topLeading) {
        if page.moves {
            Media("below").fillWidth().fillHeight().accessibility(role: page.leaves ? "" : "none").id("below")
        }
        ZStack(alignment: .topLeading) {
            Rect().fill(page.surface).fillWidth().fillHeight().pressOpacity(1).accessibility(role: "none").onTap {}.id("backdrop")
            Media("content").fillWidth().frame(height: page.room).margin(top: page.top).takesFocus(focuses).accessibility(role: page.covered ? "none" : "")
            if page.sections != nil {
                ZStack(alignment: .topLeading) {
                    Rect().fill(page.surface).fillWidth().fillHeight().pressOpacity(1).accessibility(role: "none").onTap {}
                    Pager(selection: section) {
                        for s in page.sections.pages key s.id {
                            ZStack(alignment: .topLeading) {
                                Media(s.id).fillWidth().frame(height: s.room).margin(top: s.top).takesFocus(focuses)
                            }.fillWidth().fillHeight().blocksPaging(!page.sections.turns)
                        }
                    }.onChange { section = newValue; emit("section", newValue) }.onPage { place = position }.fillWidth().fillHeight().id("navigation.pages")
                }.fillWidth().frame(height: page.sections.height)
            }
            if page.search != nil {
                ZStack(alignment: .topLeading) {
                    ZStack(alignment: .bottomLeading) {
                        Rect().fill(.background).fillWidth().fillHeight().pressOpacity(1).accessibility(role: "none").onTap {}
                        HStack(spacing: 3, alignment: .center) {
                            SearchField(page.search.prompt, text: $query).frame(height: 30).fillWidth().onChange { emit("query", newValue) }.id("navigation.search")
                            ZStack(alignment: .center) {
                                Path("M0 0L11 11M11 0L0 11").frame(width: 11, height: 11).border(.grayIcon, width: 1.6).lineCap("round")
                            }.frame(width: 30, height: 30).cornerRadius(15).hoverColor(.highlight)
                                .onTap { emit("cancel") }.accessibility(page.search.cancel, role: "button").id("navigation.search.cancel")
                        }.padding(leading: 10, trailing: 2).fillWidth().fillHeight()
                        Divider()
                    }.fillWidth().fillHeight().id("navigation.search.band")
                }.fillWidth().frame(height: page.search.height).clip().margin(top: page.height)
            }
            if page.edge { Rect().gradient(colors: [page.surface, page.fade], stops: [0.82, 1], angle: 90).fillWidth().frame(height: page.height).pressOpacity(1).accessibility(role: "none").onTap {} }
            ZStack(alignment: .center) {
                if page.sections != nil {
                    Segments(titles: page.sections.titles, selected: section, position: place, compact: true, fit: true).onChange { section = newValue; emit("section", newValue) }
                        .accessibility(page.sections.label, role: "tabGroup").id("navigation.sections")
                } else {
                    Text(page.bar.title).font(size: 14, weight: .medium).color(.text).lineLimit(1).textAlign(.center).id("navigation.title")
                }
            }.padding(leading: page.leading, trailing: page.trailing).fillWidth().frame(height: page.height)
            HStack(spacing: page.gap, alignment: .center) {
                if page.bar.back != nil {
                    ZStack(alignment: .center) {
                        Path(env.rtl ? "M0 0L8 8L0 16" : "M8 0L0 8L8 16").frame(width: 8, height: 16).border(.text, width: 1.6).lineCap("round")
                    }.frame(width: page.button, height: page.button).glass(radius: page.button / 2, interactive: true)
                        .onTap { emit("back") }.accessibility(page.bar.back.label, role: "button").id("navigation.back")
                }
                Spacer()
                for a in page.bar.actions key a.id {
                    ZStack(alignment: .center) {
                        if a.image != "" { Image(a.image) }
                        else { Text(a.title).font(size: 14, weight: a.weight).color(.text).lineLimit(1).opacity(a.loading ? 0 : 1).padding(h: page.padding) }
                        if a.loading { InfiniteProgress(nil, lineWidth: 2).color(.text).frame(width: 18, height: 18) }
                    }.frame(minWidth: page.button, height: page.button).glass(radius: page.button / 2, interactive: true).opacity(a.enabled ? 1 : 0.5).disabled(!a.enabled)
                        .onPress { if pressed && a.menu { emit("action", a.id) } }.onTap { if !a.menu { emit("action", a.id) } }.onAccessibilityPress { emit("action", a.id) }
                        .accessibility(a.label, role: "button").id("navigation.action." + a.id)
                }
            }.padding(h: page.margin).fillWidth().frame(height: page.height)
        }.fillWidth().fillHeight().offset(x: page.away).id("page")
    }.fillWidth().fillHeight()
    """#

    let content: Screen
    let window: Screen
    let goesBack: Bool
    let sections: PageSections?
    private var bar = PageBar()
    private var search = PageSearch()
    private var motion = Motion.rest
    private var leaves = false
    private var away: CGFloat = 0
    private var look: [String: Value] = [:]

    init?(_ content: Screen, over below: Screen?) throws {
        guard below != nil || PageBar.isDeclared(by: content) else { return nil }
        (self.content, goesBack) = (content, below != nil)
        sections = PageSections(of: content) { try Desktop.section($0, state: $1, of: content) }
        sections?.update()
        let first = Value.int(sections?.selected ?? 0)
        content.paintsBackground = false
        window = try Screen(document: Self.chrome.get(), title: content.title, size: below?.viewport ?? content.initialSize,
                            state: ["focuses": .bool(content.meta("acceptsFocus")?.isTruthy ?? true), "section": first, "place": first], rightToLeft: content.rightToLeft, images: content.images)
        window.takeTheme(of: content)
        window.embedded = { [weak self] name in name == "content" ? content : self?.sections?.screen(of: name) ?? (name == "below" ? self.flatMap(Desktop.screen(under:)) : nil) }
        window.hasKeyboard = { [weak content] in content?.hasKeyboard() == true }
        window.returned = { [weak content] in content?.returned?() }
        window.keyScreen = { [weak self, weak content] in self.flatMap { $0.leaves ? Desktop.screen(under: $0) : $0.shownSection } ?? content }
        window.turnsSection = { [weak self] in self?.sections?.selectNext() == true }
        window.emitted = { [weak self] name, args in
            guard let self else { return false }
            switch name {
            case "back": return Desktop.goBack()
            case "section": args.first?.asInt.map { self.sections?.select($0) }
            case "query": find(args.first?.asString ?? "")
            case "cancel": endSearch()
            case "key": if !takesKey(args) { window.passEvent() }
            default: args.first?.asString.map(perform)
            }
            return true
        }
    }

    var isMoving: Bool { if case .rest = motion { false } else { true } }
    private var isUnseen: Bool { if case .opens = motion { true } else { false } }
    private var moves: Bool { !PressFades.areInstant && !content.reducesMotion }

    var popoverOpener: Screen {
        let id = window.hit(window.menuPoint, Screen.interactive)?.element.style.id
        return id?.hasPrefix("navigation.") == true ? window : shownSection ?? content
    }

    var shownSection: Screen? { sections?.spec == nil ? nil : sections?.screen }
    var documents: [Screen] { [content] + (sections?.screens.compactMap { $0 } ?? []) }

    private func perform(_ id: String) {
        guard let action = bar.actions.first(where: { $0.button.id == id }), action.runs, let button = window.elementFrame("navigation.action." + id) else { return }
        content.openMenus(under: button) { content.send(action.event, action.arguments) }
    }

    private func find(_ text: String) {
        if search.isShown, search.finds(text) { content.send("search", [.string(text)]) }
    }

    @discardableResult
    fileprivate func endSearch() -> Bool {
        guard search.isShown, let slot = PageSearch.slot(of: content) else { return false }
        content.runtime.set(slot, .bool(false))
        _ = search.finds("")
        content.send("search", [.string("")])
        return true
    }

    private func takesKey(_ arguments: [Value]) -> Bool {
        guard let name = arguments.first?.asString, let modifiers = arguments.last else { return false }
        if PageSearch.offers(name, to: content), content.offers("key", [.string(name), modifiers, .bool(false)]) { return true }
        switch name {
        case "escape": return endSearch()
        case "tab":
            window.unfocus()
            content.key(name, modifiers: modifiers.asList?.contains(.string("shift")) == true ? 1 : 0)
        default: return false
        }
        return true
    }

    private func followSearch(at time: Double) {
        guard let slot = PageSearch.slot(of: content) else { return }
        let shown = content.runtime.value(of: slot)?.isTruthy == true
        if shown != search.isShown {
            if !shown {
                window.unfocus()
                find("")
            }
            search.show(shown, slides: moves && !look.isEmpty, at: time)
            window.show(["query": .string("")])
            if shown { window.wantFocus(PageSearch.field, selectAll: false) }
        }
        guard shown else { return }
        let isIdle = !leaves && content.hasKeyboard() && !window.holdsKeyboard && !window.showsMenu && window.selectedText == nil
        if search.takesKeyboard(whenIdle: isIdle) { window.wantFocus(PageSearch.field, selectAll: false) }
    }

    func takesReturn() -> Bool {
        guard let done = bar.done(of: content) else { return false }
        if done.runs { content.send(done.event) }
        return true
    }

    func open() { if goesBack { motion = .opens } }

    func rest() {
        motion = .rest
        window.painter.poses = [:]
        window.nested["below"] = nil
    }

    func restIfUnseen() { if isUnseen { rest() } }

    func drag(by distance: CGFloat) -> CGFloat {
        let swipe = LoomPageTurn.swipe(by: distance, width: window.viewport.width)
        motion = .held(swipe.frame)
        loom_host_redraw()
        return swipe.travelled
    }

    func returnToRest() {
        guard case let .held(frame) = motion else { return }
        motion = moves ? .starts(LoomPageTurn(returningFrom: frame, width: window.viewport.width, duration: PageBar.motion)) : .rest
        loom_host_redraw()
    }

    func leave(at time: Double) -> Bool {
        guard goesBack, !isUnseen, moves else { return false }
        let turn = LoomPageTurn(isPush: false, width: window.viewport.width, duration: PageBar.motion, shown: isMoving ? frame(at: time) : nil)
        (leaves, away, motion) = (true, turn.frame(at: turn.duration).upperX, .starts(turn))
        return true
    }

    private func frame(at time: Double) -> LoomPageTurn.Frame? {
        switch motion {
        case .rest, .opens: return nil
        case let .held(frame): return frame
        case let .starts(turn): return turn.frame(at: 0)
        case let .turns(turn, start): return turn.frame(at: time - start)
        }
    }

    func rests(in size: CGSize, scale: Double, time: Double) -> Bool {
        let list = content.fitList(in: size, inset: PageBar.inset, scale: scale, time: time).list, top = list == nil ? PageBar.height : 0
        bar.update(from: content)
        sections?.update()
        if !leaves { sections?.reportShown() }
        followSearch(at: time)
        if !isUnseen, size.width != window.viewport.width { rest() }
        switch motion {
        case .opens: motion = moves ? .turns(LoomPageTurn(isPush: true, width: size.width, duration: PageBar.motion), since: time) : .rest
        case let .starts(turn): motion = .turns(turn, since: time)
        case let .turns(turn, start) where time - start >= turn.duration:
            motion = .rest
            Desktop.screen(under: self)?.nested["below"] = nil
        default: break
        }
        let shown = frame(at: time), forward: CGFloat = window.rightToLeft ? -1 : 1
        var poses = shown.map { shown in
            ["below": CardMotion.Pose(x: Double(shown.lowerX * forward)), "backdrop": CardMotion.Pose(opacity: shown.backdrop),
             "page": CardMotion.Pose(x: Double((shown.upperX - away) * forward), opacity: shown.opacity)]
        } ?? [:]
        let shownSections = sections?.look(in: size, scale: scale, time: time, drawn: window.nestedScreens)
        let hidden = search.hidden(at: time)
        if let hidden, hidden > 0 { poses[PageSearch.band] = CardMotion.Pose(y: -hidden * PageSearch.height) }
        window.painter.poses = poses
        var look = bar.content(of: content, sections: sections?.spec == nil ? nil : sections?.titles, back: goesBack, in: size.width) { [type = window.type] title, size, weight in
            type.block(Typesetter.Key(spans: [Span(text: title, face: type.palette.face(FontSpec(size: size, weight: weight)), ink: Ink(0, 0, 0))], width: .infinity, limit: 1)).size.width.rounded(.up)
        }
        let values: [String: Value] = [
            "moves": .bool(shown != nil), "leaves": .bool(leaves), "away": .double(Double(away)), "surface": Card.hex(content.background), "fade": Card.hex(content.background.opaque(0)),
            "top": .double(Double(top)), "room": .double(Double(max(0, size.height - top))), "edge": .bool(shownSections?.scrolled ?? (list.map { $0.scrollOffset.y > 0 } == true)),
            "sections": shownSections?.value ?? .null, "covered": .bool(shownSections != nil),
            "height": .double(Double(PageBar.height)), "button": .double(Double(PageBar.button)), "gap": .double(Double(PageBar.gap)), "margin": .double(Double(PageBar.margin)),
            "padding": .double(Double(PageBar.padding)),
        ]
        look.merge(values) { $1 }
        if hidden != nil {
            let words = content.environment.strings
            look["search"] = .record(["height": .double(PageSearch.height), "prompt": .string(words["SearchField.Search"] ?? "Search"), "cancel": .string(words["VoiceOver.Common.Close"] ?? "Close")])
        }
        if look != self.look {
            self.look = look
            window.show(["page": .record(look)])
        }
        if let selected = sections?.selected, selected != window.runtime.value(of: "section")?.asInt {
            window.cancelScroll()
            window.show(["section": .int(selected), "place": .int(selected)])
        }
        return !isMoving
    }
}

extension Desktop {
    private(set) static var leaving: Page? {
        get { window.leaving }
        set { window.leaving = newValue }
    }

    static var document: Screen? { layers.last?.page?.content ?? screen }

    static func page(of document: Screen) -> Page? { layers.last { $0.document === document }?.page }

    static var isTurning: Bool { leaving != nil || layers.last?.page?.isMoving == true }

    static func screen(under page: Page) -> Screen? {
        guard page !== leaving else { return layers.last?.screen }
        return layers.firstIndex { $0.page === page }.flatMap { $0 > 0 ? layers[$0 - 1].screen : nil }
    }

    static func settleCoveredPages() {
        let pages = layers.reversed().lazy.compactMap(\.page)
        pages.first?.restIfUnseen()
        for page in pages.dropFirst().prefix(while: \.isMoving) { page.rest() }
    }

    static func goBack() -> Bool { isTurning || close() }

    static func endSearch() -> Bool { layers.last?.page?.endSearch() == true }

    static func turnBack(from page: Page) -> Bool {
        dropSwipe()
        guard page.leave(at: page.window.clock.advanced) else { return false }
        leaving = page
        screen = page.window
        return true
    }

    static func finishTurn() {
        guard leaving != nil else { return }
        leaving = nil
        layers.last?.screen.parent = nil
        screen = layers.last?.screen
        loom_host_redraw()
    }
}
