import CLoomBridge
#if !LOOM_PORTABLE
import class LoomCoreAnimationCA.LoomMenuWindow
#endif
import Foundation
import LoomBridge
import LoomCore
import LoomGeometry
@_exported import struct LoomCore.LoomMenuEntry
@_exported import struct LoomCore.LoomMenuMotion
@_exported import enum LoomCore.LoomMenuNavigation

public enum LoomMenuLayout {
    public static let minWidth: CGFloat = LoomMenuSubtree.minWidth
    public static let clickMaxHeight: CGFloat = LoomMenuSubtree.clickMaxHeight
    public static let hoverMaxHeight: CGFloat = LoomMenuSubtree.hoverMaxHeight

    public static func naturalSize(_ view: LoomView, maxWidth: CGFloat = .infinity) -> CGSize {
        view.updateNow()
        return view.measurePage(in: CGSize(width: maxWidth, height: CGFloat.infinity))
    }

    public static func measure(_ view: LoomView, maxHeight: CGFloat, screenHeight: CGFloat, screenWidth: CGFloat = .infinity, entries: [LoomMenuEntry] = []) -> CGSize {
        let free = naturalSize(view), limit = LoomMenuSizing.widthLimit(screenWidth: screenWidth, minWidth: minWidth) ?? .infinity
        let natural = free.width > limit ? naturalSize(view, maxWidth: limit) : free
        let sizing = LoomMenuSizing(natural: natural, minWidth: minWidth, maxHeight: maxHeight, screenHeight: screenHeight, screenWidth: screenWidth, entries: entries)
        if let scrolls = view.runtime.value(of: "scrolls"), scrolls.isTruthy != sizing.scrolls {
            view.runtime.set("scrolls", .bool(sizing.scrolls))
        }
        let size = sizing.size
        view.frame = CGRect(origin: .zero, size: size)
        view.updateNow()
        return size
    }
}

public final class LoomMenuPresenter {
    public enum AppearMode {
        case click, hover
        public var maxHeight: CGFloat { self == .click ? LoomMenuLayout.clickMaxHeight : LoomMenuLayout.hoverMaxHeight }
    }

    public struct Style {
        public var backdrop: LoomMenuPanel.Backdrop
        public var dark, rim, consumeOutsideClick, keyboardSubmenus: Bool
        public var fill: LoomColor, cornerRadius: CGFloat
        public init(backdrop: LoomMenuPanel.Backdrop, dark: Bool, fill: LoomColor, cornerRadius: CGFloat = LoomMenuPanel.cornerRadius, rim: Bool = true, consumeOutsideClick: Bool = false, keyboardSubmenus: Bool = false) {
            (self.backdrop, self.dark, self.fill, self.cornerRadius) = (backdrop, dark, fill, cornerRadius)
            (self.rim, self.consumeOutsideClick, self.keyboardSubmenus) = (rim, consumeOutsideClick, keyboardSubmenus)
        }
    }

    final class Level {
        var entries: [LoomMenuEntry]
        let window: LoomMenuWindow, surface: LoomMenuSurface, content: LoomView
        var parentRow: Int?, source: AnyObject?
        var clickReceipt: Value?
        var location: (() -> CGRect?)?
        var selected: Int?, hovered: Int?

        init(entries: [LoomMenuEntry], window: LoomMenuWindow, surface: LoomMenuSurface, content: LoomView, parentRow: Int?) {
            (self.entries, self.window, self.surface, self.content, self.parentRow) = (entries, window, surface, content, parentRow)
        }

        var frame: CGRect {
            get { window.convertToScreen(surface.frame) }
            set { surface.frame = window.convertFromScreen(newValue) }
        }

        func contains(_ screenPoint: CGPoint) -> Bool { surface.contains(screenPoint) }
        func target(_ row: Int, holding receipt: Value? = nil) -> (rect: CGRect, receipt: Value)? {
            if receipt != .bool(true), let page = content.presentedPage, (try? page.scope(presented: true)) == nil { content.updateNow() }
            return try? content.popoverTarget("menu.\(row)", holding: receipt)
        }
    }

    public struct TopPanel {
        public let view: LoomHost
        public var size: CGSize, extra: CGFloat
        public var alignsToOuterFrame = false
        public var appear: ((CGPoint) -> Void)?, shown: ((CGFloat) -> Void)?

        public init(view: LoomHost, size: CGSize? = nil, extra: CGFloat = 0, appear: ((CGPoint) -> Void)? = nil, shown: ((CGFloat) -> Void)? = nil) {
            (self.view, self.size, self.extra, self.appear, self.shown) = (view, size ?? view.frame.size, extra, appear, shown)
        }
    }

    public static let topPanelOverlap = LoomMenuPlacement.topPanelOverlap, topPanelDrop = LoomMenuPlacement.topPanelDrop

    public private(set) var style: Style
    public let appearMode: AppearMode
    public var name: String?, maxHeight: CGFloat
    public var betterInside = false, bottomAnchor = false, staysAtTrigger = false
    public var anchorRect: CGRect?
    public var blocksParentInput = false, usesWindowKeyboardRouting = false
    public var onPick: (([Int]) -> Void)?
    public var onHover: (([Int], LoomMenuEntry) -> Void)?
    public var onClose: (() -> Void)?, onShow: (() -> Void)?
    public var onLevel: ((LoomView, AnyObject?) -> Void)?, onLoadMore: ((AnyObject?) -> Void)?
    public var onEvent: ((String, [Value]) -> Bool)?
    public var shouldPick: (([Int], LoomMenuEntry) -> Bool)?
    public var rootSource: AnyObject?, firstRow: Int?
    public var announceAccessibility: ((LoomView) -> Void)?
    public weak var morphOwner: LoomHost?
    public var topPanel: TopPanel?
    public var topPanelWindow: LoomMenuWindow? { topPanelShown ? host : nil }
    public weak var sidePanelWindow: LoomHostWindow?

    private let entries: [LoomMenuEntry]
    private let makeContent: (Value) -> LoomView
    private(set) var levels: [Level] = []
    private var mountingLevels = 0
    private var host: LoomMenuWindow?
    private var topPanelShown = false
    private weak var parentWindow: LoomHostWindow?
    private weak var parentView: LoomHost?
    private var monitor: LoomEventMonitor?, openingPress: LoomOpeningPress?
    private var interacted = false, trigger = (at: CGPoint.zero, time: 0.0)
    private var stack: LoomBridgeObject?, identities: [Value: UInt64] = [.null: 0]
    private var entriesRevision: UInt64 = 0, wakeTimer: Timer?
    public private(set) var isClosed = false
    public private(set) var pickedRow: (entry: LoomMenuEntry, content: LoomView, rect: CGRect)?

    private static var shown = ModalStack<LoomMenuPresenter>()

    public init(entries: [LoomMenuEntry], style: Style, appearMode: AppearMode = .click, maxHeight: CGFloat? = nil, makeContent: @escaping (Value) -> LoomView) {
        (self.entries, self.style) = (LoomMenuEntry.purify(entries), style)
        (self.appearMode, self.maxHeight, self.makeContent) = (appearMode, maxHeight ?? appearMode.maxHeight, makeContent)
    }

    deinit { teardown() }

    static func click(in runtime: LoomRustSession, id: String, at point: CGPoint, perform: () -> Bool) -> Bool {
        guard id.hasPrefix("menu."), let level = shown.last(where: { $0.active != nil })?.levels.first(where: { $0.content.runtime === runtime }) else { return perform() }
        if let page = level.content.presentedPage, (try? page.scope(presented: true)) == nil { level.content.updateNow() }
        guard let hit = level.content.pressedInstance(at: point), hit.target.style.id == id else { return false }
        let previous = level.clickReceipt
        defer { level.clickReceipt = previous }
        level.clickReceipt = .list([.int(Int(truncatingIfNeeded: hit.page)), .int(Int(truncatingIfNeeded: hit.identity))])
        return perform()
    }

    public static var isShown: Bool { isShown(excluding: []) }

    package static var front: AnyObject? { shown.last { $0.active != nil }?.active }

    public static func isShown(excluding names: [String]) -> Bool {
        LoomMenuVisibilityPolicy.isShown(shown.presented, excluding: names) { ($0.isClosed, $0.name) }
    }

    public static func closeAll() { for presenter in shown.presented { presenter.close() } }

    #if DEBUG
    public var liveDocument: AnyObject?

    public func reloadDocument(_ document: Document, context: LoomUIContext) {
        for (index, level) in levels.enumerated() {
            level.content.reload(context: context, document: document)
            resize(level, at: index)
            level.content.postLayoutChange()
        }
    }
    #endif

    public var menuFrame: CGRect? { levels.first?.frame }

    public var windows: [LoomMenuWindow] { host.map { [$0] } ?? [] }

    private static var keepOpen = LoomMenuKeepOpenToken<LoomMenuPresenter>()

    public static func keepOpenOnNextMouseUp(for view: LoomHost? = nil) {
        keepOpen.arm(from: shown.presented) { presenter in
            guard let view else { return true }
            return presenter.topPanel.map { view.isInside($0.view) } ?? false
        }
    }

    private var hasSourceWindow: Bool { parentWindow != nil && parentView?.owningWindow === parentWindow }
    public static func topPanelFrame(menu rect: CGRect, size: CGSize, extra: CGFloat, alignsToOuterFrame: Bool = false) -> CGRect {
        var place = LoomMenuPlace(CGSize(width: rect.width - 2 * LoomMenuPlacement.inset, height: rect.height - 2 * LoomMenuPlacement.inset), shown: rect)
        (place.panelWidth, place.panelHeight, place.extra, place.outer) = (size.width, size.height, extra, alignsToOuterFrame)
        return place.placed.panel.tokenRect
    }

    public func show(event: LoomInputEvent, from view: LoomHost) {
        LoomView.releaseActivePointerLock()
        guard !entries.isEmpty, let window = event.eventWindow ?? view.owningWindow, let screen = window.menuScreen ?? .main else { return }
        LoomMenuWindow.finishDismissals(over: window)
        if appearMode == .click, let press = LoomOpeningPress.current(in: window, event: event) {
            openingPress = press
            press.onRelease = { [weak self, weak window] point, dragged in
                self?.releaseOpeningPress(at: window.map { $0.menuPoint($0.convertPoint(fromScreen: point)) } ?? point, dragged: dragged)
            }
            press.protect()
        }
        LoomMenuPresenter.shown.push(self)
        parentWindow = window
        parentView = view
        if let morphOwner { LoomModalMorphContext.registerOwner(morphOwner) }
        let (level, opened) = makeLevel(entries, screen: screen, parentRow: nil, source: rootSource)
        trigger = (window.menuPoint(event.locationInWindow), event.timestamp)
        let placed = place(level.surface.panel.frame.size, button: appearMode == .hover ? view.screenFrame : nil) {
            let pointer = LoomMenuScreen.pointer
            ($0.x, $0.y, $0.pointerX, $0.pointerY) = (trigger.at.x, trigger.at.y, pointer.x, pointer.y)
            ($0.event, $0.numbered, $0.bottom) = (event.eventKind.rawValue, event.eventNumber != 0, bottomAnchor)
        }
        levels.append(level); apply(opened, to: level); level.frame = placed.frame.tokenRect; fitHost()
        level.window.show(asMain: level.surface.panel.backdrop == .glass)
        if appearMode == .click || LoomMenuPanel.motion?.show != nil { level.surface.panel.animateShow(anchor: CGPoint(x: placed.x, y: placed.y)) }
        else { level.surface.fadeIn() }
        if let announceAccessibility { announceAccessibility(level.content) }
        else { level.content.postLayoutChange() }
        if let topPanel { presentTopPanel(topPanel, at: placed, over: level) }
        if let firstRow { select(level, firstRow, animated: false) }
        guard hasSourceWindow else { close(); return }
        install()
        onShow?()
    }

    private func presentTopPanel(_ panel: TopPanel, at placed: LoomMenuPlaced, over level: Level) {
        level.window.addTopPanel(panel.view, frame: placed.panel.tokenRect, content: placed.strip.tokenRect, below: level.surface); topPanelShown = true; fitHost()
        panel.shown?(level.surface.panel.bounds.height)
        if let appear = panel.appear { appear(panel.view.point(fromScreen: CGPoint(x: placed.cursorX, y: placed.cursorY))) }
        else { level.window.showTopPanel(from: CGPoint(x: placed.panelX, y: placed.panelY)) }
    }

    private func fitHost() { host?.fit() }
    private func makeHost() -> LoomMenuWindow { let w = LoomMenuWindow(over: parentWindow, dark: style.dark); host = w; return w }

    private func makeLevel(_ entries: [LoomMenuEntry], screen: LoomMenuScreen, parentRow: Int?, source: AnyObject?, from mouse: CGPoint? = nil, keyboard: Bool = false) -> (Level, LoomMenuStep) {
        let content = makeContent(.list(entries.map { $0.data }))
        content.backgroundToken = "clear"
        content.preservesPointerFocus = { _ in true }
        let size = LoomMenuLayout.measure(content, maxHeight: maxHeight, screenHeight: screen.menuHeight, screenWidth: screen.menuWidth, entries: entries)
        let surface = LoomMenuSurface(content: content, style: (style.backdrop, style.dark, style.fill, style.cornerRadius, style.rim), size: size, scale: screen.scale)
        let panel = surface.panel
        let window = host ?? makeHost()
        window.add(surface)
        let level = Level(entries: entries, window: window, surface: surface, content: content, parentRow: parentRow)
        level.source = source
        panel.moved = { [weak self, weak level] event in
            guard let self, let level, self.levels.last(where: { $0.contains(LoomMenuScreen.pointer) }) === level else { return }
            level.content.mouseMoved(with: event)
            self.pointerMoved(in: level)
        }
        panel.exited = { [weak self, weak level] event in
            guard let self, let level else { return }
            level.content.mouseExited(with: event)
            self.pointerExited(level)
        }
        content.onEmit = { [weak self, weak level] name, args in
            guard let self, let level else { return }
            if name == "menuLoadMore" { self.onLoadMore?(level.source); return }
            if name != "menuPick", name != "menuOpen" { if self.onEvent?(name, args) == true { self.closeAll() }; return }
            if let index = args.first?.asInt { self.activate(level, row: index, byMouse: name == "menuPick") }
        }
        mountingLevels += 1
        defer { mountingLevels -= 1 }
        let step = hand(entries, at: levels.count, parentRow: parentRow, from: mouse, keyboard: keyboard)
        onLevel?(content, source)
        return (level, step)
    }

    #if LOOM_PORTABLE
    public func wear(_ style: Style) {
        self.style = style
        for level in levels { level.surface.panel.wear(dark: style.dark, fill: style.fill) }
    }
    #endif

    public func update(source: AnyObject, entries: [LoomMenuEntry]) {
        guard !isClosed else { return }
        let entries = LoomMenuEntry.purify(entries)
        for (index, level) in levels.enumerated() where level.source === source {
            guard index < levels.count, levels[index] === level else { continue }
            let step = hand(entries, at: index, parentRow: level.parentRow)
            apply(step)
            if step.dismiss == index { return }
            level.entries = entries
            if index + 1 < levels.count { levels[index + 1].parentRow = row(step.childParent) }
            apply(step, to: level, dismissing: false)
            level.content.runtime.set("items", .list(entries.map { $0.data }))
            resize(level, at: index)
            if let row = row(step.present) { presentSubmenu(from: level, row: row) }
        }
    }

    @discardableResult
    public func updateSubmenu(source: AnyObject, entries: [LoomMenuEntry]) -> Bool {
        guard !isClosed else { return false }
        let entries = LoomMenuEntry.purify(entries); guard !entries.isEmpty else { return false }
        var found = false
        for (index, level) in levels.enumerated() where LoomMenuSubtree.replaceSubmenu(&level.entries, source: source, with: entries) {
            found = true
            for (row, entry) in level.entries.enumerated() where entry.source === source {
                apply(loom_menu_stack_loaded(stackID, index, row, LoomMenuArrival()))
            }
        }
        return found
    }

    private func resize(_ level: Level, at index: Int) {
        guard let screen = level.window.menuScreen ?? parentWindow?.menuScreen else { return }
        let size = LoomMenuLayout.measure(level.content, maxHeight: maxHeight, screenHeight: screen.menuHeight, screenWidth: screen.menuWidth, entries: level.entries)
        let old = level.frame, placed = place(size, shown: old, parent: index == 0 ? nil : levels[index - 1]), frame = placed.frame.tokenRect
        guard frame != old else { return }
        level.frame = frame
        if index == 0, topPanel != nil, topPanelShown { host?.moveTopPanel(to: placed.panel.tokenRect) }
        fitHost()
        if index == 0 { topPanel?.shown?(level.surface.panel.bounds.height) }
    }

    private func place(_ content: CGSize, shown: CGRect? = nil, row: CGRect? = nil, button: CGRect? = nil, parent: Level? = nil,
                       opening: (inout LoomMenuPlace) -> Void = { _ in }) -> LoomMenuPlaced {
        let owner = parentWindow, screen = owner?.menuScreen
        var place = LoomMenuPlace(content, shown: shown, row: row, button: button, source: anchorRect, parent: parent?.frame,
                                  owner: screen == nil ? nil : owner?.menuFrame, screen: screen?.visibleFrame)
        (place.stays, place.inside, place.full, place.rtl) = (staysAtTrigger, betterInside, owner?.fillsScreen == true, LoomView.interfaceRightToLeft)
        if let panel = topPanel {
            (place.panelWidth, place.panelHeight, place.extra, place.outer) = (panel.size.width, panel.size.height, panel.extra, panel.alignsToOuterFrame)
            (place.stripWidth, place.stripHeight) = (panel.view.frame.width, panel.view.frame.height)
        }
        opening(&place)
        return place.placed
    }

    private func install() {
        guard monitor == nil else { return }
        monitor = LoomMenuMonitor(over: parentWindow, source: parentView, crossings: blocksParentInput, owns: { [weak self] window in
            self?.windows.contains { $0 === window } == true
        }, handle: { [weak self] event in self?.isClosed == false ? self?.handle(event) : event },
        sourceMoved: { [weak self] in if self?.hasSourceWindow == false { self?.close() } },
        closeAll: { [weak self] in self?.closeAll() }, close: { [weak self] in self?.close() })
    }

    func handle(_ event: LoomInputEvent) -> LoomInputEvent? {
        if openingPress?.consume(event) == true { return nil }
        let routedEvent = host.map { $0.route(event) } ?? event
        let eventWindow = routedEvent?.eventWindow
        let inMenu = routedEvent.map { host?.takes($0) == true } == true
        let isSidePanel = sidePanelWindow != nil && eventWindow === sidePanelWindow
        let isParentEvent = !inMenu && parentWindow != nil && eventWindow === parentWindow
        let expandedWindow = topPanelWindow != nil ? topPanel?.view.owningWindow : nil
        let hasExpandedTopPanel = expandedWindow != nil && expandedWindow !== topPanelWindow
        let kind = LoomMenuEventPolicy.EventKind(routedEvent ?? event), pointer = LoomMenuScreen.pointer
        let frame = appearMode == .hover ? parentView?.screenFrame : nil
        let context = LoomMenuEventPolicy.Context(hover: appearMode == .hover, consumeOutside: style.consumeOutsideClick,
            blocksParent: blocksParentInput, windowKeyboard: usesWindowKeyboardRouting, inMenu: inMenu,
            sidePanel: isSidePanel, parentEvent: isParentEvent, routed: routedEvent != nil,
            expanded: hasExpandedTopPanel, inExpanded: hasExpandedTopPanel && eventWindow === expandedWindow,
            top: kind == .leftMouseUp && routedEvent.map { host?.isTopPanel($0, view: topPanel?.view) == true } == true,
            moved: hypot(pointer.x - trigger.at.x, pointer.y - trigger.at.y), held: event.timestamp - trigger.time,
            hoverKnown: frame != nil, hoverInside: frame.map { holds(pointer, button: $0) } ?? false)
        switch LoomMenuEventPolicy.route(kind, stack: stackID, context: context, interacted: &interacted, wake: wake, consumeKeepOpen: { Self.keepOpen.consume(for: self) }) {
        case .passThrough: return routedEvent
        case .swallow: return nil
        case .pick: releaseOpeningPress(at: pointer, dragged: true); return nil
        case let .handleKeyDown(swallowIfUnhandled): return handleKeyDown(event) || swallowIfUnhandled ? nil : event
        case .consumeOutsideDrag:
            LoomMenuMonitor.followPress(event) {
                let d = LoomMenuEventPolicy.outsideClickMonitor(sameButton: $0, isDrag: $1, isUp: $2); return (d.swallows, d.removesMonitor)
            }
            closeAll(); return nil
        case let .closeAll(swallow): closeAll(); return swallow ? nil : routedEvent
        case .closeAllAsync: DispatchQueue.main.async { [weak self] in self?.closeAll() }; return routedEvent
        case let .closeUnanimated(swallow): close(animated: false); return swallow ? nil : routedEvent
        case let .checkHover(swallow): return swallow ? nil : routedEvent
        }
    }

    private var active: Level? { levels.last }

    private func releaseOpeningPress(at point: CGPoint, dragged: Bool) {
        (openingPress, interacted) = (nil, true)
        guard !isClosed, let (level, row) = LoomMenuPointer.openingPressTarget(dragged: dragged, levels: levels,
            contains: { $0.content.bounds.contains($0.content.point(fromScreen: point)) }, row: { self.row(in: $0, at: point) }) else { return }
        activate(level, row: row, byMouse: true)
    }

    @discardableResult
    public func handleKeyDown(_ event: LoomInputEvent) -> Bool {
        guard let level = active else { return false }
        let press = LoomMenuKeyPress(event)
        var text: [UInt8] = []
        func add(_ s: String) -> UInt32 { text.append(contentsOf: s.utf8); return UInt32(clamping: s.utf8.count) }
        let stroke = LoomMenuStroke(time: ProcessInfo.processInfo.systemUptime, name: add(press.key ?? ""), characters: add(press.characters),
                                    prefix: add(press.returnKey?.prefix ?? ""), rtl: LoomView.interfaceRightToLeft, withCommand: press.command,
                                    repeated: press.isRepeat, shortcut: press.shortcut != nil, enter: press.returnKey != nil)
        let step = loom_menu_stack_key(stackID, stroke, text, text.count)
        apply(step)
        let immediate = step.action == 7 && step.reveals && mountingLevels == 0
            && level.entries.indices.contains(step.selected) && level.entries[step.selected].hasSubmenu
        if immediate, let id = level.content.firstScroll()?.scrollInstance {
            _ = level.content.runtime.request([.string("scrollFlight"), .int(Int(truncatingIfNeeded: id)), .bool(false)], observing: true)
        }
        apply(step, to: step.action == 3 ? active : level, dismissing: false, animated: !immediate)
        switch step.action {
        case 0: return false
        case 2: closeAll()
        case 4: activate(level, row: step.row, byMouse: false)
        case 5: invokeKeyEquivalent(press.shortcut ?? "")
        default: break
        }
        return true
    }

    public func invokeKeyEquivalent(_ key: String) {
        guard let level = active, let row = LoomMenuNavigation.keyEquivalent(level.entries, key: key) else { return }
        select(level, row)
        let location = level.content.popoverLocation("menu.\(row)")
        let step = loom_menu_stack_shortcut(stackID, levels.count - 1, row)
        if step.opens { level.location = location }
        apply(step)
    }

    func select(_ level: Level, _ row: Int?, reveals: Bool = true, animated: Bool = true) {
        guard let index = levels.firstIndex(where: { $0 === level }) else { return }
        apply(loom_menu_stack_select(stackID, index, row ?? -1, reveals), to: level, animated: animated)
    }

    private var stackID: UInt64 { stack?.id ?? 0 }

    private func row(_ value: Int) -> Int? { value < 0 ? nil : value }

    private func hand(_ entries: [LoomMenuEntry], at level: Int, parentRow: Int?, from mouse: CGPoint? = nil, keyboard: Bool = false) -> LoomMenuStep {
        var text: [UInt8] = []
        func add(_ s: String) -> UInt32 { text.append(contentsOf: s.utf8); return UInt32(clamping: s.utf8.count) }
        let rows = entries.map { entry in
            let id = identities[entry.id] ?? UInt64(identities.count)
            identities[entry.id] = id
            return LoomMenuRowText(id: id, source: entry.source.map { UInt64(UInt(bitPattern: ObjectIdentifier($0))) } ?? 0,
                                   title: add(entry.title), searchable: add(entry.titleWithoutEmoji), equivalent: add(entry.key), flags: entry.menuFlags)
        }
        let step = loom_menu_stack_rows(stackID, level, parentRow ?? -1, style.keyboardSubmenus, mouse != nil, Double(mouse?.x ?? 0), Double(mouse?.y ?? 0),
                                        keyboard, rows, rows.count, text, text.count)
        if stack == nil { stack = try? LoomBridgeObject(step.stack) }
        return step
    }

    private func apply(_ step: LoomMenuStep, to level: Level? = nil, dismissing: Bool = true, animated: Bool = true) {
        if stack != nil { entriesRevision = step.revision }
        wake(after: step.wake)
        if dismissing, let from = row(step.dismiss), from < levels.count { dismiss(from: from, clearing: step.cleared) }
        guard let level else { return }
        if step.hovers {
            level.hovered = row(step.hovered)
            level.content.runtime.set("hovered", .int(step.hovered))
        }
        if step.selects {
            level.selected = row(step.selected)
            level.content.runtime.set("selected", .int(step.selected))
            if step.reveals, let row = level.selected { level.content.reveal(id: "menu.\(row)", animated: animated, flash: false) }
            speak()
        }
    }

    private func speak() {
        #if LOOM_PORTABLE
        for level in levels { level.content.surface.speak(level !== active ? nil : level.selected.flatMap { level.content.element(id: "menu.\($0)") }) }
        #endif
    }

    func activate(_ level: Level, row: Int, byMouse: Bool, shortcut: Bool = false) {
        guard !isClosed, level.entries.indices.contains(row) else { return }
        guard levels.contains(where: { $0 === level }), hasSourceWindow else { close(); return }
        let entry = level.entries[row]
        switch LoomMenuSubtree.activation(entry, byMouse: byMouse) {
        case .ignore: return
        case let .submenu(focus):
            presentSubmenu(from: level, row: row, keyboard: focus == .keyboard)
            return
        case .pick: break
        }
        let path = self.path(level, row: row), revision = entriesRevision
        if let shouldPick, !shouldPick(path, entry) { return }
        guard !isClosed, revision == entriesRevision else { return }
        let rect = level.target(row, holding: byMouse && level.content.runtime.isHandlingDirectInput ? level.clickReceipt ?? .bool(true) : nil)?.rect
        guard shortcut || rect != nil else { close(); return }
        wakeTimer?.invalidate(); wakeTimer = nil
        if let rect, let image = LoomModalMorphContext.picture(of: level.content, rect) {
            LoomModalMorphContext.register(image: image, screenRect: level.content.windowScreenRect(rect))
        }
        pickedRow = (entry, level.content, rect ?? .null)
        onPick?(path)
        pickedRow = nil; closeAll()
    }

    private func path(_ level: Level, row: Int) -> [Int] {
        guard let index = levels.firstIndex(where: { $0 === level }) else { return [row] }
        return LoomMenuSubtree.path(levels: levels[...index].lazy.map(\.parentRow), row: row)
    }

    private func wake(after seconds: Double) {
        guard seconds != -2 else { return }
        wakeTimer?.invalidate()
        wakeTimer = seconds < 0 || isClosed ? nil : Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.wakeUp() }
        if let wakeTimer { RunLoop.main.add(wakeTimer, forMode: .common) }
    }

    func wakeUp() {
        let mouse = LoomMenuScreen.pointer
        let spots = levels.map { level in
            let shown = level.content.presentedPage
            let point = shown == nil ? .zero : level.content.projectedPoint(fromView: level.content.point(fromScreen: mouse))
            return LoomMenuPointerSpot(page: shown?.id ?? 0, x: point.x, y: point.y, inside: level.contains(mouse))
        }
        let step = loom_menu_stack_due(stackID, spots, spots.count)
        let found = levels.indices.contains(step.level) ? levels[step.level] : nil
        apply(step)
        if step.action == 4 { closeAll(); return }
        guard let level = found, !isClosed else { return }
        switch step.action {
        case 1: presentSubmenu(from: level, row: step.row)
        case 2: pointerMoved(in: level, rested: true)
        case 3:
            guard level.entries.indices.contains(step.row) else { return }
            guard hasSourceWindow else { close(); return }
            onHover?(path(level, row: step.row), level.entries[step.row])
        case 5:
            if let location = level.location, location() == nil { close(); return }
            activate(level, row: step.row, byMouse: false, shortcut: true)
        default: break
        }
    }

    static func pointerRows(in content: LoomView, entries: [LoomMenuEntry], at point: CGPoint, includingHighlight: Bool) -> (hovered: Int?, highlighted: Int?) {
        guard let page = content.presentedPage else { return (nil, nil) }
        let p = content.projectedPoint(fromView: point)
        let hit = loom_menu_rows(page.id, entries.map(\.menuFlags), entries.count, p.x, p.y, includingHighlight)
        return (hit.hovered < 0 ? nil : hit.hovered, hit.highlighted < 0 ? nil : hit.highlighted)
    }

    private func pointerRows(in level: Level, at screenPoint: CGPoint, includingHighlight: Bool) -> (hovered: Int?, highlighted: Int?) {
        Self.pointerRows(in: level.content, entries: level.entries, at: level.content.point(fromScreen: screenPoint), includingHighlight: includingHighlight)
    }

    private func row(in level: Level, at screenPoint: CGPoint) -> Int? { pointerRows(in: level, at: screenPoint, includingHighlight: false).hovered }

    func pointerMoved(in level: Level, at mouse: CGPoint = LoomMenuScreen.pointer, rested: Bool = false) {
        guard let index = levels.firstIndex(where: { $0 === level }) else { return }
        let child = levels.dropFirst(index + 1).first
        var page: UInt64 = 0, point = CGPoint.zero
        if let shown = level.content.presentedPage {
            (page, point) = (shown.id, level.content.projectedPoint(fromView: level.content.point(fromScreen: mouse)))
        }
        let submenu = child?.frame.insetBy(dx: LoomMenuPlacement.inset, dy: LoomMenuPlacement.inset) ?? .zero
        apply(loom_menu_stack_pointer(stackID, index, LoomMenuPointerEvent(page: page, x: point.x, y: point.y, screenX: mouse.x, screenY: mouse.y,
            submenu: .init(submenu), handles: onHover != nil, rested: rested)), to: level)
    }

    private func pointerExited(_ level: Level) {
        let frame = appearMode == .hover ? parentView?.screenFrame : nil
        let inside = frame.map { holds(LoomMenuScreen.pointer, button: $0) } ?? false
        apply(loom_menu_stack_exited(stackID, levels.firstIndex { $0 === level } ?? levels.count, onHover != nil, frame != nil, inside), to: level)
    }

    private func holds(_ point: CGPoint, button: CGRect) -> Bool { button.contains(point) || levels.contains { $0.contains(point) } }

    private func dismiss(from index: Int, clearing: Bool) {
        let removed = levels[index...]
        levels.removeSubrange(index...)
        if clearing, let parent = levels.last {
            parent.selected = nil
            parent.content.runtime.set("selected", .int(-1))
            speak()
        }
        speak()
        for level in removed {
            release(level)
            level.surface.dismiss { [weak self] in self?.fitHost() }
        }
    }

    private func release(_ level: Level) {
        level.content.onEmit = nil
    }

    func presentSubmenu(from level: Level, row: Int, keyboard: Bool = false) {
        guard let index = levels.firstIndex(where: { $0 === level }), !isClosed, row >= 0, row < level.entries.count else { return }
        let entry = level.entries[row]
        let step = loom_menu_stack_child(stackID, index, row, entry.submenu.isEmpty, entry.loadSubmenu != nil, keyboard)
        apply(step, to: step.selects && levels.indices.contains(index + 1) ? levels[index + 1] : nil)
        guard step.action != 0 else { return }
        guard hasSourceWindow, let screen = level.window.menuScreen ?? parentWindow?.menuScreen ?? .main, let target = level.target(row) else { close(); return }
        if !step.opens {
            guard step.load != 0, let load = entry.loadSubmenu else { return }
            let request = step.load
            load { [weak self, weak level, weak source = entry.source] entries in
                let entries = LoomMenuEntry.purify(entries)
                guard let self, let level, !self.isClosed, let at = self.levels.firstIndex(where: { $0 === level }) else { return }
                let current = level.entries.indices.contains(row) ? level.entries[row] : nil
                let arrival = LoomMenuArrival(request: request, under: self.row(in: level, at: LoomMenuScreen.pointer) ?? -1, nonempty: !entries.isEmpty,
                                              sameSource: current?.source === source, hasSource: source != nil)
                let answer = loom_menu_stack_loaded(self.stackID, at, row, arrival)
                guard answer.opens else { return }
                guard self.hasSourceWindow, level.target(row, holding: target.receipt) != nil else { self.close(); return }
                level.entries[row].submenu = entries; level.entries[row].loadSubmenu = nil
                guard answer.action != 0 else { return }
                self.presentSubmenu(from: level, row: row, keyboard: answer.action == 2)
            }
            return
        }
        let (child, opened) = makeLevel(entry.submenu, screen: screen, parentRow: row, source: entry.source, from: LoomMenuScreen.pointer, keyboard: keyboard)
        select(level, row)
        guard let itemRect = level.target(row, holding: target.receipt)?.rect else { close(); return }
        let placed = place(child.surface.panel.frame.size, row: level.content.screenRect(itemRect), parent: level) {
            ($0.rowWidth, $0.rowHeight) = (itemRect.width, itemRect.height)
        }
        levels.append(child); apply(opened, to: child); speak(); child.frame = placed.frame.tokenRect; fitHost()
        child.surface.panel.animateShow(anchor: CGPoint(x: placed.x, y: placed.y), fromScale: LoomMenuPanel.submenuAppearScale)
        child.content.postLayoutChange()
    }

    public func closeAll() { LoomMenuPresenter.closeAll(); close() }
    public func close() { close(animated: true) }
    private func close(animated: Bool) {
        guard !isClosed else { return }
        isClosed = true
        LoomMenuPresenter.shown.remove(self)
        let closing = levels
        levels.removeAll()
        teardown()
        for level in closing { release(level) }
        host?.dismiss(over: parentWindow, animated: animated)
        (host, stack) = (nil, nil); topPanelShown = false; onClose?()
        if let owner = morphOwner { DispatchQueue.main.async { [weak owner] in if let owner { LoomModalMorphContext.clearOwner(owner) } } }
    }

    private func teardown() {
        openingPress = nil; monitor?.cancel(); monitor = nil
        wakeTimer?.invalidate(); wakeTimer = nil
    }
}
