import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
import LoomLayoutPlans

final class Card {
    static let header: CGFloat = 56
    static let inset: CGFloat = 46
    static let footer: CGFloat = 60
    static let gap: CGFloat = 4
    static let margin: CGFloat = 12
    static let reach: CGFloat = 20
    static let patience = 0.2
    static let dimming = Double(0x99) / 255

    private static let floating = LoomLayoutPlan(document: LoomPlans.floating, reusesResults: true)
    private static let chrome = Result { try LoomCompiler.compile(source) }
    private static let source = #"""
    meta background = "clear"
    state modal = false
    state covers = false
    state focuses = false
    state card = nil

    ZStack(alignment: .topLeading) {
        if covers { Media("below").fillWidth().fillHeight().accessibility(role: modal ? "none" : "") }
        ZStack(alignment: .topLeading) {
            if modal { Rect().fill(card.dims ? "#00000099" : "clear").fillWidth().fillHeight().pressOpacity(1).accessibility(role: "none").onTap { emit("close") }.id("dim") }
            ZStack(alignment: .topLeading) {
                Rect().fill("clear").fillWidth().fillHeight().accessibility(role: "none").onTap {}
                if card.header {
                    ZStack(alignment: .topLeading) {
                        Rect().fill("clear").fillWidth().fillHeight().accessibility(role: "none").onTap {}
                        if card.edge { Rect().gradient(colors: [card.surface, card.fade], stops: [0.82, 1], angle: 90).fillWidth().fillHeight() }
                        VStack(spacing: 0, alignment: .center) {
                            Text(card.title).font(size: 14, weight: .medium).color(.text).lineLimit(2).textAlign(.center)
                        }.justify(.center).padding(h: 56).fillWidth().fillHeight()
                        if card.closes {
                            ZStack(alignment: .center) {
                                Path("M0 0L11 11M11 0L0 11").frame(width: 11, height: 11).border(.grayIcon, width: 1.6).lineCap("round")
                            }.frame(width: 36, height: 36).cornerRadius(18).hoverColor(.highlight).accessibility("Close").onTap { emit("close") }.margin(leading: 10, top: 10)
                        }
                    }.fillWidth().frame(height: 56).zIndex(1)
                }
                Media("content").fillWidth().frame(height: card.room).margin(top: card.top).takesFocus(focuses)
                if card.button != nil {
                    Button(card.button) { emit("primary") }.fontSize(14).frame(width: card.width - 40, height: 40).cornerRadius(20)
                        .background(card.destructive ? "red" : "accent").disabled(!card.enabled).margin(leading: 20, top: card.height - 60)
                }
            }.frame(width: card.width, height: card.height).background(card.surface).cornerRadius(card.radius).clip()
                .shadow(color: .black, radius: card.blur, y: 0, opacity: card.shadow).margin(leading: card.x, top: card.y).id("card")
        }.fillWidth().fillHeight().id("whole")
    }.fillWidth().fillHeight()
    """#

    let content: Screen
    let window: Screen
    let isModal: Bool
    let hasKeys: Bool

    struct Anchor {
        private weak var screen: Screen?
        private weak var element: Element?
        private let id: String

        init(screen: Screen, element: Element) {
            self.screen = screen
            self.element = element
            id = element.style.id
        }

        func moved(from old: Screen, to next: Screen) -> Anchor? {
            guard screen === old else { return self }
            return id.isEmpty ? nil : Anchor(screen: next, id: id)
        }

        private init(screen: Screen, id: String) {
            self.screen = screen
            self.id = id
        }

        mutating func visibleFrame() -> CGRect? {
            guard let screen, Desktop.containsAnchorScreen(screen) else { return nil }
            if let element {
                if let frame = screen.popoverAnchorFrame(for: element) { return frame }
                if LoomLazyAnchor.isAttached(element, in: screen.runtime) { return nil }
            }
            guard !id.isEmpty, let replacement = screen.visiblePopoverAnchor(id: id) else { return nil }
            element = replacement.element
            return replacement.frame
        }
    }

    struct Pointer {
        let point: CGPoint?
        let held: Bool
    }

    private(set) var frame = CGRect.zero
    private(set) var control: CGRect?
    private(set) var anchor: Anchor?
    private var size: CGSize?
    private var look: [String: Value] = [:]
    private var pointer: Pointer?
    private var leftAt: Double?
    private var motion: CardMotion
    private var dim = 0.0

    init?(_ content: Screen, over below: Screen?, at control: CGRect?, anchor: Anchor? = nil) throws {
        guard let presentation = content.meta("presentation")?.asString, presentation == "modal" || presentation == "popover" else { return nil }
        (self.content, self.control, self.anchor, isModal) = (content, control, anchor, presentation == "modal")
        let takesFocus = content.meta("acceptsFocus")?.isTruthy ?? isModal
        hasKeys = isModal || takesFocus
        motion = below == nil || PressFades.areInstant ? CardMotion() : CardMotion(isModal ? .bottomToCenter : .alpha, still: content.reducesMotion)
        content.paintsBackground = false
        window = try Screen(document: Self.chrome.get(), title: content.title, size: below?.viewport ?? Self.windowSize(for: content),
                            state: ["modal": .bool(isModal), "covers": .bool(below != nil), "focuses": .bool(takesFocus)], rightToLeft: content.rightToLeft)
        window.takeTheme(of: content)
        window.embedded = { [weak self] in $0 == "content" ? content : self.flatMap(Desktop.screen(under:)) }
        window.keyScreen = { [weak self, weak content] in self.flatMap { $0.hasKeys ? nil : Desktop.screen(under: $0) } ?? content }
        window.emitted = { [weak content] name, _ in
            guard let content else { return false }
            return name == "primary" ? content.send(name) : Desktop.close(content)
        }
    }

    func goOn(from old: Card) { (motion, dim) = (old.motion, old.dim) }

    func moveAnchor(from old: Screen, to next: Screen) { anchor = anchor?.moved(from: old, to: next) }

    var closesItself: Bool { !isModal && content.meta("autoclose")?.isTruthy != false }
    var followsAnchor: Bool { anchor != nil }

    func track(_ pointer: Pointer) {
        guard closesItself else { return }
        self.pointer = pointer
        trackLeave(in: frame)
    }

    private func trackLeave(in frame: CGRect) {
        guard let pointer else { return }
        let stays = pointer.held || window.showsMenu || pointer.point.map {
            frame.insetBy(dx: -Self.reach, dy: -Self.reach).contains($0) || control?.contains($0) == true
        } == true
        if !stays, leftAt == nil { loom_host_redraw() }
        leftAt = stays ? nil : leftAt ?? .infinity
    }

    func hasResized(to size: CGSize) -> Bool { !isModal && self.size.map { $0 != size } == true }

    func pointerLeft(at time: Double) -> Bool {
        guard let left = leftAt.map({ min($0, time) }) else { return false }
        leftAt = left
        let rest = Self.patience - (time - left)
        if rest > 0 { loom_host_wake(rest) }
        return rest <= 0
    }

    func followAnchor(in size: CGSize, tracksPointer: Bool) -> Bool {
        guard let visible = anchor?.visibleFrame() else { return false }
        var placement = frame
        if visible != control {
            control = visible
            placement = popoverFrame(in: size)
            if placement != frame { loom_host_redraw() }
        }
        if tracksPointer { trackLeave(in: placement) }
        return true
    }

    func takesEscape(_ modifiers: UInt32) -> Bool {
        !isModal && !window.keepsShortcuts && (content.takes("escape", modifiers: modifiers) || Desktop.close(content))
    }

    func leave() -> Bool {
        guard motion.leave() else { return false }
        window.nested["below"] = nil
        window.paintsBackground = false
        window.runtime.set("covers", .bool(false))
        return true
    }

    func moves(under light: inout Double, at time: Double) -> Bool {
        motion.advance(to: time)
        if isModal, !motion.leaves { dim = Double(ModalDimHandover.alpha(of: CGFloat(Self.dimming), under: CGFloat(light))) }
        light *= 1 - dim * motion.whole.opacity
        window.painter.poses = motion.poses(dimmed: dim / Self.dimming)
        return motion.isRunning
    }

    func fit(in size: CGSize, under light: inout Double, scale: Double, time: Double) {
        self.size = self.size ?? size
        _ = moves(under: &light, at: time)
        var look = isModal ? modal(in: size, scale: scale, time: time) : popover(in: size)
        look["x"] = .double(Double(window.rightToLeft ? size.width - frame.maxX : frame.minX))
        look["y"] = .double(Double(frame.minY))
        look["width"] = .double(Double(frame.width))
        look["height"] = .double(Double(frame.height))
        look["dims"] = .bool(dim > 0)
        guard look != self.look else { return }
        self.look = look
        window.show(["card": .record(look)])
    }

    private static func length(_ key: String, _ content: Screen) -> CGFloat? { content.meta(key)?.asFiniteDouble.flatMap { $0 > 0 ? CGFloat($0) : nil } }

    private static func width(_ content: Screen) -> CGFloat { max(280, length("width", content) ?? 340) }

    private static func windowSize(for content: Screen) -> CGSize {
        let usual = content.initialSize
        return content.options?.size ?? CGSize(width: max(usual.width, width(content) + 80), height: max(usual.height, 700))
    }

    static func hex(_ ink: Ink) -> Value { .string("#" + String(UInt64(ink.packed) + 0x1_0000_0000, radix: 16).dropFirst()) }

    private func modal(in size: CGSize, scale: Double, time: Double) -> [String: Value] {
        let title = content.document.title, closes = content.meta("closeButton")?.isTruthy == true, button = content.meta("button")?.asString
        let hasHeader = content.meta("header")?.isTruthy ?? (!title.isEmpty || closes), edged = content.meta("headerEdge")?.isTruthy != false
        let footer = button == nil ? 0 : Self.footer, width = max(1, min(Self.width(content), size.width - 2 * Self.margin))
        let limit = min(900, max(100, size.height - 130 - footer))
        let natural = content.measure(width: width, limit: limit, inset: hasHeader ? Self.inset : 0, scale: scale, time: time)
        let top = hasHeader && natural.list == nil ? Self.header : 0
        let height = min(limit, natural.list == nil ? Self.length("height", content) ?? natural.height + top : natural.height) + footer
        frame = ModalContainerLayout.centered(CGSize(width: width, height: min(height.rounded(.up), size.height)), in: size)
        let isScrolled = natural.list.map { $0.scrollOffset.y > 0 } == true
        let edge = edged && (isScrolled || content.meta("headerActive")?.isTruthy == true)
        var look: [String: Value] = [
            "header": .bool(hasHeader && (!title.isEmpty || closes || edge)), "title": .string(content.localized(title)), "closes": .bool(closes),
            "edge": .bool(edge), "top": .double(Double(top)), "room": .double(Double(max(0, frame.height - top - footer))),
            "surface": Self.hex(content.background), "fade": Self.hex(content.background.opaque(0)), "radius": .int(20), "blur": .int(14), "shadow": .double(0.24),
        ]
        if let button {
            func slot(_ name: String) -> Value? { content.meta(name)?.asString.flatMap { content.runtime.value(of: $0) } }
            let state = slot("buttonState")?.fields ?? [:]
            look["button"] = .string(content.localized(state["title"]?.asString ?? button))
            look["enabled"] = .bool((slot("buttonEnabled") ?? state["enabled"])?.isTruthy ?? true)
            look["destructive"] = .bool(state["destructive"]?.isTruthy ?? (content.meta("buttonStyle")?.asString == "destructive"))
        }
        return look
    }

    private func popoverFrame(in size: CGSize) -> CGRect {
        let width = Self.length("width", content) ?? 300, height = Self.length("height", content) ?? 300, margin = Self.margin
        let room = CGSize(width: size.width - 2 * margin, height: size.height - 2 * margin)
        if let control {
            let body = Self.floating.evaluate("popover", [
                .double(room.width), .double(room.height), .double(width), .double(height),
                .double(control.minX - margin), .double(control.minY - margin), .double(control.width), .double(control.height),
                .string("below"), .double(Self.gap), .int(0),
            ]).frame("body")
            if body.width >= 2, body.height >= 2 { return body.offsetBy(dx: margin, dy: margin) }
        }
        return ModalContainerLayout.centered(CGSize(width: max(1, min(width, room.width)), height: max(1, min(height, room.height))), in: size)
    }

    private func popover(in size: CGSize) -> [String: Value] {
        frame = popoverFrame(in: size)
        let token = content.meta("popoverBackground")?.asString.flatMap { ColorRef(string: $0) }, isClear = content.meta("background")?.asString == "clear"
        let surface = token.map { content.type.palette.ink($0, "background") } ?? (isClear ? .clear : content.background)
        return ["room": .double(Double(frame.height)), "surface": Self.hex(surface), "radius": .double(Double(min(18, min(frame.width, frame.height) / 2))),
                "blur": .int(4), "shadow": .double(surface.a > 0 ? 0.3 : 0)]
    }
}

extension Screen {
    var showsMenu: Bool { painter.hostMenu != nil || openMenu != nil || nestedScreens.contains(where: \.showsMenu) }

    fileprivate var popoverOrigin: (frame: CGRect?, anchor: Card.Anchor?) {
        if let element = hit(menuPoint, Self.interactive)?.element {
            return (popoverAnchorFrame(for: element), Card.Anchor(screen: self, element: element))
        }
        return (menuPoint == .zero ? nil : CGRect(origin: placement.apply(menuPoint), size: .zero), nil)
    }
}

extension Desktop {
    struct Layer {
        let document: Screen
        let card: Card?
        var page: Page?

        var screen: Screen { card?.window ?? page?.window ?? document }
        var documents: [Screen] { page?.documents ?? [document] }

        func holds(_ screen: Screen) -> Bool { documents.contains { $0 === screen } }

        func leave() {
            screen.makeWay()
            page?.window.unfocus()
            page?.sections?.leave()
            for document in documents {
                document.unfocus()
                document.reportSteps()
            }
        }
    }

    static var layersChanged: (() -> Void)?
    private static var popoverPointer: Card.Pointer? {
        get { window.popoverPointer }
        set { window.popoverPointer = newValue }
    }

    static var card: Card? { layers.last?.card }
    static var reader: Screen? { (layers.last { $0.card?.hasKeys != false } ?? layers.first)?.document }
    static func reads(_ document: Screen) -> Bool { layers.last { $0.card?.hasKeys != false }.map { $0.holds(document) } ?? layers.first?.holds(document) == true }

    static func screen(under card: Card) -> Screen? {
        layers.firstIndex { $0.card === card }.flatMap { $0 > 0 ? layers[$0 - 1].screen : nil }
    }

    fileprivate static func containsAnchorScreen(_ screen: Screen) -> Bool {
        sequence(first: screen) { $0.enclosing }.contains { source in layers.contains { $0.holds(source) || $0.page?.window === source } }
    }

    static func start(with document: Screen) throws -> Screen {
        guard document.options?.isFixture != true else { return document }
        serve(document)
        let layer = try layer(document, over: nil)
        begin(with: layer)
        return layer.screen
    }

    private static func layer(_ document: Screen, over below: Screen?, at control: CGRect? = nil, anchor: Card.Anchor? = nil, asPage: Bool = true) throws -> Layer {
        let card = try Card(document, over: below, at: control, anchor: anchor)
        return Layer(document: document, card: card, page: card == nil ? try Page(document, over: asPage ? below : nil) : nil)
    }

    static func begin(with layer: Layer) {
        back = { endSearch() || goBack() }
        finishTurn()
        layers = []
        popoverPointer = nil
        push(layer)
    }

    private static func push(_ layer: Layer) {
        for document in layer.documents { giveKeyboard(to: document, sections: layer.page?.sections) }
        if layer.card == nil { for covered in layers { covered.screen.departures = [] } }
        layers.append(layer)
        screen = layer.screen
    }

    private static func giveKeyboard(to document: Screen, sections: PageSections? = nil) {
        document.hasKeyboard = { [weak document, weak sections] in document.map { reads($0) && sections?.takesKeys($0) != false } == true }
    }

    #if os(Linux) || os(Windows)
    static func replace(_ old: Screen, with next: Screen) throws {
        func index() -> Int? { layers.firstIndex { $0.document === old } }
        if old.wearsOpenerTheme, let index = index() {
            if index > 0 { next.takeTheme(of: layers[index - 1].document) } else { next.keepOpenerTheme(of: old) }
        }
        guard !next.shows(old) else { return }
        finishTurn()
        dropSwipe()
        (index().map { layers[$0].screen } ?? old).makeWay()
        old.reportSteps()
        next.continues(old)
        loom_host_redraw()
        guard let index = index() else {
            if screen === old { screen = next }
            return
        }
        let shown = layers[index]
        let layer = try layer(next, over: index > 0 ? layers[index - 1].screen : nil, at: shown.card?.control, anchor: shown.card?.anchor,
                              asPage: shown.card != nil || shown.page?.goesBack == true)
        if let card = shown.card { layer.card?.goOn(from: card) }
        layer.screen.departures = shown.screen.departures
        old.served?(next)
        for document in layer.documents { giveKeyboard(to: document, sections: layer.page?.sections) }
        for card in layers[(index + 1)...].compactMap(\.card) {
            card.moveAnchor(from: old, to: next)
            if let bar = shown.page?.window, let newBar = layer.page?.window { card.moveAnchor(from: bar, to: newBar) }
        }
        layers[index] = layer
        screen = layers.last?.screen
    }
    #endif

    static func show(_ next: Screen, from opener: Screen, asPage: Bool = true) throws {
        finishTurn()
        dropSwipe()
        let isPopover = next.meta("presentation")?.asString == "popover"
        let origin = isPopover ? (page(of: opener)?.popoverOpener ?? opener).popoverOrigin : (frame: nil, anchor: nil)
        guard origin.anchor == nil || origin.frame != nil else { return }
        let kept = isPopover ? layers.firstIndex { $0.holds(opener) } ?? 0 : 0
        if let replaced = layers.dropFirst(kept + 1).first(where: { $0.card?.closesItself == true }) { close(replaced.document, fades: !isPopover) }
        guard let below = screen else { return }
        let layer = try layer(next, over: below, at: origin.frame, anchor: origin.anchor, asPage: asPage)
        if layer.page != nil { settleCoveredPages() }
        layer.page?.open()
        serve(next)
        push(layer)
        if let pointer = popoverPointer, let point = pointer.point, origin.frame?.contains(point) == true { layer.card?.track(pointer) }
        below.makeWay()
        below.exit()
        if layer.card?.hasKeys != false { below.release(except: next) }
        loom_host_redraw()
    }

    @discardableResult
    static func close() -> Bool { layers.last.map { close($0.document) } == true }

    @discardableResult
    static func close(_ document: Screen, includingPopovers: Bool = true, fades: Bool = true) -> Bool {
        guard let first = layers.firstIndex(where: { $0.holds(document) }), first > 0 else { return false }
        let previous = card, next = first + 1
        let end = includingPopovers ? layers[next...].firstIndex { $0.card?.isModal != false } ?? layers.endIndex : next
        let closed = layers[first..<end]
        layers.removeSubrange(first..<end)
        screen = layers.last?.screen
        if layers.count == first, let page = closed.first?.page, turnBack(from: page) {
            page.window.flights?.end(in: page.content)
            page.window.depart(closed.dropFirst(), fades: fades)
        } else {
            layers[first - 1].screen.depart(closed, fades: fades)
        }
        if card !== previous, let pointer = popoverPointer { card?.track(pointer) }
        for layer in closed.reversed() {
            layer.leave()
        }
        loom_host_redraw()
        return true
    }

    static func leavePopovers(at p: CGPoint) {
        while let card, !card.isModal, !card.window.showsMenu, !card.frame.contains(p), close() {}
    }

    static func trackPopovers(at point: CGPoint?, held: Bool) {
        let pointer = Card.Pointer(point: point, held: held)
        popoverPointer = pointer
        card?.track(pointer)
    }

    static func arrange(in size: CGSize, scale: Double, time: Double) {
        while layers.count > 1, let card, card.hasResized(to: size) || (!card.followsAnchor && card.pointerLeft(at: time)), close() {}
        var light = 1.0
        if let page = leaving {
            page.window.departures.removeAll { !$0.moves(under: &light, at: time) }
            if page.rests(in: size, scale: scale, time: time) { finishTurn() }
        }
        for layer in layers.reversed() {
            layer.screen.departures.removeAll { !$0.moves(under: &light, at: time) }
            if let page = layer.page, !page.rests(in: size, scale: scale, time: time) { continue }
            guard let card = layer.card else { break }
            card.fit(in: size, under: &light, scale: scale, time: time)
        }
    }

    static func followPopoverAnchors(in size: CGSize, at time: Double) {
        let visible = layers.reversed().prefix { $0.card != nil }
        for anchored in visible.reversed().compactMap(\.card) where anchored.followsAnchor {
            guard layers.contains(where: { $0.card === anchored }) else { continue }
            if !anchored.followAnchor(in: size, tracksPointer: anchored === card) {
                close(anchored.content, includingPopovers: false, fades: false)
            }
        }
        while let card, card.followsAnchor, card.pointerLeft(at: time), close() {}
    }

    static func takesReturn() -> Bool { reader.map(accept) == true }

    static func holder(of id: String) -> Screen? {
        if let stage, layers.last?.document === stage.screen, let held = stage.holder(of: id) { return held }
        for layer in layers.reversed() where layer.card?.isModal != false || layer.document.hasElement(id) {
            return layer.page.flatMap { page in ([layer.document, page.shownSection, page.window].compactMap { $0 }).first { $0.hasElement(id) } } ?? layer.document
        }
        return screen
    }

    private static func accept(_ document: Screen) -> Bool { page(of: document)?.takesReturn() == true || document.meta("returnKey")?.asString.map { document.send($0) } == true }

    private static func serve(_ document: Screen) {
        document.served = serve
        document.returned = { [weak document] in _ = document.map(accept) }
        document.emitted = { [weak document] name, args in
            guard let document else { return false }
            return window(of: document).perform {
                switch name {
                case "open": return open(args, from: document) { try show($0, from: document) }
                case "openWindow": return open(args, from: document) { _ = try openWindow($0) }
                case "fullScreen": return fullScreen(args, from: document)
                case "close": return close(document) || closeWindow(of: document)
                case "dragFiles": return document.runtime.trust >= .app && dragFiles(FileDrag.paths(args), from: document)
                case "launchFlight": return document.launchFlight(args)
                default: return false
                }
            }
        }
    }

    private static func closeWindow(of document: Screen) -> Bool {
        guard window !== main, layers.first?.holds(document) == true else { return false }
        window.close()
        return true
    }

    private static func open(_ args: [Value], from opener: Screen, showing: (Screen) throws -> Void) -> Bool {
        guard let name = args.first?.asString else { return false }
        do { try showing(sibling(name, state: args.count > 1 ? args[1].fields ?? [:] : [:], of: opener)) } catch { Log.warn("\(error)") }
        return true
    }

    private static func sibling(_ name: String, state: [String: Value], of opener: Screen) throws -> Screen {
        guard let options = try opener.options?.sibling(name) else { throw Failure("cannot open \(name): its folder has no such document") }
        let next = try Screen(options, state: state), needs = next.unmetNeeds
        guard needs.isEmpty else { throw Failure("\(name) needs \(needs.joined(separator: ", "))") }
        next.takeTheme(of: opener)
        return next
    }

    static func section(_ name: String, state: [String: Value], of content: Screen) throws -> Screen {
        let section = try sibling(name, state: state, of: content)
        serve(section)
        section.returned = { [weak content] in _ = content.map(accept) }
        return section
    }
}
