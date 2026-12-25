#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation
import LoomSpelling

public final class LoomTypesetEditor: LoomTextEditor, LoomDocumentTextInput {
    public static var copiesText: (String) -> Bool = { _ in false }
    public static var pastesText: () -> String? = { nil }
    public static var speller: LoomSpellingChecker?
    static var editors = LoomWeakSet<LoomTypesetEditor>()

    public private(set) weak var view: LoomView?
    public var caretColor: LoomColor? { didSet { refresh() } }
    public var selectionColor: LoomColor? { didSet { refresh() } }
    public var keyHandler: ((LoomInputEvent) -> Bool)?
    public var pressHandler: ((_ event: LoomInputEvent, _ native: () -> Void) -> Void)?
    public var commandHandler: ((_ name: String, _ native: () -> Void) -> Bool)?
    public var pasteHandler: ((_ native: () -> Void) -> Void)?
    public var onProcessEditing: ((NSRange) -> Void)?

    let typeset: TextEditorTypesetterLayout
    public private(set) lazy var editedText: LoomEditorText = {
        let text = LoomEditorText(typeset)
        text.refresh = { [weak self] in self?.refreshAll() }
        return text
    }()
    private let texts = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private let page: LoomView
    private var below: [LoomHostView] = []
    private var above: [LoomHostView] = []
    private var carets: [LoomHostView] = []
    private var dots: [Shape] = []
    private var dragsText = false
    private var isPressed = false

    public init(attributes: [NSAttributedString.Key: Any]? = nil) {
        let attributes = attributes ?? [.font: LoomFont.systemFont(ofSize: LoomFont.systemFontSize), .foregroundColor: LoomColor.black]
        typeset = TextEditorTypesetterLayout()
        page = LoomView(document: LoomAttributedTextDocument.document, trust: .app, rendersInitially: false, hostTextRegistry: texts, usesContextInk: true)
        (page.isEventLess, page.acceptsFocus, page.allowsHitTest) = (true, false, { _ in false })
        page.backgroundToken = "clear"
        super.init(typeset, history: TextEditorUndoStack(), attributes: attributes, substitutions: .init(quote: false, dash: false, correction: false, replacement: false))
        typeset.onEdit = { [weak self] range, delta, characters, attributes in
            self?.processEdit(range: range, delta: delta, characters: characters, attributes: attributes) { self?.onProcessEditing?(range) }
        }
        Self.editors.insert(self)
    }

    deinit { ([page] + below + above + carets).forEach { $0.removeFromSuperview() } }

    public func attach(to view: LoomView) {
        self.view = view
        view.documentTextInput = self
        view.onHostPrimaryPointer = { [weak self] in self?.routePointer($0, at: $1) ?? false }
        view.onKeyboardFocus = { [weak self] in self?.setFocused($0) }
        view.onHostLayout = { [weak self] in self?.layout() }
        view.onHostScrollWheel = { [weak self] in self?.handleScrollWheel($0) ?? false }
        focused = view.window?.focusTarget === view
        view.masksToBounds = true
        view.addSubview(page)
        layout()
    }

    public func detach() {
        guard let view else { return }
        unmark()
        if view.documentTextInput === self { view.documentTextInput = nil }
        view.onHostPrimaryPointer = nil
        view.onKeyboardFocus = nil
        view.onHostLayout = nil
        view.onHostScrollWheel = nil
        setFocused(false)
        isPressed = false
        self.view = nil
        (below + above + carets + [page]).forEach { $0.removeFromSuperview() }
        (below, above, carets) = ([], [], [])
    }

    public override func setAttributedText(_ text: NSAttributedString, undoable: Bool = false) {
        super.setAttributedText(text, undoable: undoable)
        if !undoable { refresh() }
    }

    public func handleKey(_ event: LoomInputEvent) -> Bool { keyHandler?(event) ?? false }

    public func performCommand(_ name: String) -> Bool {
        var done = true
        if commandHandler?(name, { done = performAction(name, sender: nil) }) == true { return done }
        return performAction(name, sender: nil)
    }

    private func refreshAll() {
        (needsFullRedraw, paintIsCurrent) = (true, false)
        refresh()
    }

    public var isApplyingHistory: Bool { (history as? TextEditorUndoStack)?.isApplying == true }

    public func registerUndo(_ action: @escaping () -> Void) {
        if !isApplyingHistory { closeUndoGroup() }
        (history as? TextEditorUndoStack)?.register(action)
    }

    public func clearHistory() {
        closeUndoGroup()
        history.removeAllActions()
    }

    public func paste(_ text: String) {
        guard let pasteHandler else { return insertPasted(text) }
        pasteHandler { insertPasted(text) }
    }

    private func insertPasted(_ text: String) {
        guard isEditable else { return }
        unmark()
        _ = edit(.other, replacing: selection, with: NSAttributedString(string: text, attributes: typingAttributes), checks: true)
    }

    public func picture(in area: CGRect, scale: CGFloat) -> LoomPixelImage? {
        guard view != nil, length > 0, !area.isEmpty else { return nil }
        page.setContextualPaint(nil)
        defer { paintDots(in: page.bounds) }
        guard let text = page.snapshotImage(scale: scale) else { return nil }
        var drawing = LoomPictureDrawing(size: area.size, scale: scale)
        drawing.draw(text, in: CGRect(x: page.frame.minX - area.minX, y: area.maxY - page.frame.maxY, width: page.frame.width, height: page.frame.height))
        return drawing.image()
    }

    private func routePointer(_ event: LoomInputEvent, at point: CGPoint) -> Bool {
        guard isPressed || event.eventKind == .primaryDown else { return false }
        isPressed = event.eventKind != .primaryUp
        guard dragsText else {
            guard let pressHandler, event.eventKind == .primaryDown else { return press(event, at: point) }
            var taken = true
            pressHandler(event) { taken = press(event, at: point) }
            return taken
        }
        let drag = LoomTextDrop.offer(withinApplication: true, isEditable: isEditable)
        let action = dropAction(at: point, offer: LoomTextDropOffer(copy: drag.copy, move: drag.move, generic: false), fromSelf: true)
        guard event.eventKind != .primaryDragged else { return true }
        dragsText = false
        if event.eventKind == .primaryUp { _ = drop(isVisible(point) ? action : .none, at: point) { nil } }
        endDrag()
        finishTextDrag(movedAway: false)
        return event.eventKind == .primaryUp || press(event, at: point)
    }

    override var viewport: CGSize? { view?.bounds.size }
    override func location(of event: LoomInputEvent) -> CGPoint { view?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow }
    override func isVisible(_ point: CGPoint) -> Bool { view?.visibleRect.contains(point) == true }
    override func takeFocus() { _ = view.map { $0.window?.makeFirstResponder($0) } }
    override func scrollEnclosingView(toward event: LoomInputEvent) { view?.scrollToVisible(CGRect(origin: location(of: event), size: .zero)) }
    override func revealInEnclosingView(_ rect: CGRect) { view?.scrollToVisible(rect) }
    override func startDrag(_ text: NSAttributedString, frame: CGRect, event: LoomInputEvent) { dragsText = isEditable }
    override func pastedText(rich _: Bool) -> NSAttributedString? { Self.pastesText().map { NSAttributedString(string: $0, attributes: typingAttributes) } }
    override func writeCopy(_ text: NSAttributedString) -> Bool { view?.copyAttributedText?(text) == true || Self.copiesText(text.string) }

    override func announceTextChange() { requestReading() }
    override func announceSelectionChange() { requestReading() }

    private func requestReading() {
        if view?.window != nil { LoomHostMotion.requestFrame() }
    }

    override func checkingResults(in range: NSRange, spelling: Bool, grammar _: Bool, typingAt caret: Int?) -> [LoomTextCheckingSession.CheckResult] {
        spelling ? misspellings(in: range, typingAt: caret).map { .spelling($0) } : []
    }

    override func display(_ base: [TextEditorPaint]?, caret: [TextEditorPaint], invalidating area: CGRect?) {
        guard let view else { return }
        if let base {
            let split = base.firstIndex { if case .text = $0 { return true } else { return false } } ?? base.count
            below = show(base[..<split].flatMap(shapes), in: below, .below)
            above = show(base[split...].flatMap(shapes), in: above, .above)
            if area == nil, split < base.count, case let .text(origin) = base[split] { showText(at: origin, in: view) }
            let marks = base[split...].flatMap(dots(under:)), before = zip(dots, marks).prefix { $0 == $1 }.count
            let after = zip(dots[before...].reversed(), marks[before...].reversed()).prefix { $0 == $1 }.count
            let changed = (dots[before...].dropLast(after) + marks[before...].dropLast(after)).reduce(CGRect.null) { $0.union($1.rect) }
            if !changed.isNull {
                dots = marks
                paintDots(in: changed)
            }
        }
        carets = show(caret.flatMap(shapes), in: carets, .above)
    }

    private typealias Shape = (rect: CGRect, color: LoomColor)

    private func shapes(_ item: TextEditorPaint) -> [Shape] {
        switch item {
        case .text, .flags: return []
        case let .selection(rect, focused): return [(rect, focused ? selectionColor ?? ink("accent", alpha: 0.3) : Self.inactiveSelection)]
        case let .caret(rect): return [(rect, caretColor ?? ink("accent"))]
        }
    }

    private func dots(under item: TextEditorPaint) -> [Shape] {
        guard case let .flags(mark, rects) = item else { return [] }
        let color = ink(mark == .spelling ? "red" : "green"), origin = page.frame.origin
        return rects.map { (CGRect(x: $0.origin.x - Double(origin.x), y: $0.origin.y - Double(origin.y), width: $0.size.width, height: $0.size.height), color) }
    }

    private func paintDots(in area: CGRect) {
        page.setContextualPaint(dots.isEmpty ? nil : .group(dots.map { .culled($0.rect, [.fill(.ellipse($0.rect), .coreGraphics($0.color))]) }), invalidating: area)
    }

    private static let inactiveSelection = LoomTheme.rgb(0xaaaaaa)

    private func ink(_ name: String, alpha: CGFloat = 1) -> LoomColor {
        let color = (view?.theme ?? .light).color(.token(name), default: name)
        return alpha == 1 ? color : color.copy(alpha: alpha) ?? color
    }

    private func show(_ shapes: [Shape], in views: [LoomHostView], _ order: LoomHostView.Order) -> [LoomHostView] {
        guard let view else { return views }
        var views = views
        let shapes = shapes.filter { $0.rect.intersects(view.bounds) }
        while views.count > shapes.count { views.removeLast().removeFromSuperview() }
        while views.count < shapes.count {
            let shape = LoomHostView()
            shape.isEventLess = true
            view.addSubview(shape, positioned: order, relativeTo: page)
            views.append(shape)
        }
        for (shown, shape) in zip(views, shapes) {
            if shown.frame != shape.rect { shown.frame = shape.rect }
            if shown.backgroundColor != shape.color { shown.backgroundColor = shape.color }
        }
        return views
    }

    private func showText(at origin: CGPoint, in view: LoomView) {
        let area = view.bounds.offsetBy(dx: -origin.x, dy: -origin.y), id = "text"
        let drawing = typeset.drawing(in: area, scale: view.backingScaleFactor)
        page.performPresentationUpdate {
            guard let drawing else {
                page.publish(LoomAttributedTextDocument.Slot.content, .list([]))
                return page.updateIfPending()
            }
            page.frame = LoomAttributedTextDocument.frame(in: CGRect(origin: origin, size: drawing.size))
            page.publish(LoomAttributedTextDocument.Slot.content, LoomHostText.spans(id: id, generation: texts.register(id, drawing), text: string))
            page.updateIfPending()
        }
    }
}

extension LoomTextInlineAttachment: TextEditorInlineItem {}
#endif
