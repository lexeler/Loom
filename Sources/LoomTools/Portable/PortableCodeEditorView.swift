#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI

public protocol LoomUndoing: AnyObject {
    var canUndo: Bool { get }
    var canRedo: Bool { get }
    func undo()
    func redo()
}

#if canImport(Darwin)
extension UndoManager: LoomUndoing {}
#endif

public final class LoomCodeEditorView: LoomHostView {
    private struct Popup {
        let list: CompletionList
        var selected = 0
    }

    static let gutter: CGFloat = 40
    static let inset = CGSize(width: 6, height: 8)
    static let font = FontSpec(size: 12.5, weight: "regular", monospaced: true)
    private static let overscan = 24
    private static let hoverDelay = 0.22
    private static let maximumCompletions = 300
    private static let maximumMatches = 5000

    public var onChange: ((String) -> Void)?
    public var onSave: (() -> Void)?
    public weak var fallbackUndoManager: LoomUndoing?
    public private(set) var language: Language = .loom
    public var isEditable = true { didSet { if isEditable != oldValue { publish() } } }
    public var changedLines: Set<Int> = [] { didSet { if changedLines != oldValue { publish() } } }
    public var theme: LoomTheme? { didSet { wearTheme() } }
    public var text: String { buffer.text }

    let view: LoomView
    private(set) var buffer = CodeBuffer()
    private(set) var isFocused = false
    private(set) var hoveredRange: NSRange?
    private var layoutPlan: CodeLayout
    private var ink = CodeEditorInk(isDark: false)
    private var marks = CodeDiagnosticMarks([], in: "")
    private var diagnostics: [LoomCodeDiagnostic] = []
    private var highlighted: [LoomCodeToken] = []
    private var brackets: (Int, Int)?
    var completionSource = CodeCompletionSource()
    private var popup: Popup?
    private var helpAnchor: (offset: Int, isSignature: Bool)?
    private var matches: [NSRange]?
    private var goal: CGFloat?
    private var dragUnit: (range: NSRange, clicks: Int)?
    private var drawnRows = 0..<0
    private var shownOffset: CGFloat = 0
    private var pendingHover: DispatchWorkItem?
    private var keys: LoomEventMonitor?

    public required init(frame: CGRect) {
        view = LoomView(document: CodeEditorDocument.document, context: LoomUIContext(theme: ink.theme(), localize: { $0 }), frame: CGRect(origin: .zero, size: frame.size), trust: .app, rendersInitially: false)
        layoutPlan = CodeLayout(buffer, width: 0, advance: Self.advance)
        super.init(frame: frame)
        view.backgroundToken = "editorBg"
        view.onEmit = { [weak self] name, values in self?.receive(name, values) }
        addSubview(view)
        relayout()
        publish()
    }

    deinit { pendingHover?.cancel() }

    static var advance: CGFloat {
        let width = LoomTextMetrics.width("0000000000", font: font) / 10
        return width > 0 ? width : 7.5
    }

    private var shownArea: CGRect { CGRect(origin: CGPoint(x: 0, y: view.element(id: "scroll")?.scrollOffset.y ?? 0), size: bounds.size) }
    private var contentHeight: CGFloat { max(bounds.height, layoutPlan.height + Self.inset.height * 2) }
    private var origin: CGPoint { CGPoint(x: Self.gutter + Self.inset.width, y: Self.inset.height) }

    public override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        view.frame = bounds
        hidePopups()
        if previous.width != bounds.width { relayout() }
        publish()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            completionSource.forgetScope()
            keys = nil
            pendingHover?.cancel()
            return hidePopups()
        }
        keys = LoomPortableInput.shared.monitor([.keyDown]) { [weak self] event in self?.takesShortcut(event) == true }
        wearTheme()
    }

    public func setText(_ text: String, language: Language) {
        guard text != buffer.text || language != self.language else { return }
        self.language = language
        if language != .loom { completionSource.forgetScope() }
        buffer.syntax = language.syntax
        buffer.reset(text)
        (diagnostics, marks, goal) = ([], CodeDiagnosticMarks([], in: ""), nil)
        hidePopups()
        relayout()
        highlight()
        publish()
        scroll(to: 0)
    }

    public func setDiagnostics(_ diagnostics: [LoomCodeDiagnostic]) {
        guard diagnostics != self.diagnostics else { return }
        self.diagnostics = diagnostics
        marks = CodeDiagnosticMarks(diagnostics, in: buffer.text)
        publish()
    }

    public func reveal(line: Int, column: Int) {
        let range = LoomSyntax.range(buffer.text, line: line, column: column)
        hidePopups()
        select { $0.select(NSRange(location: range.location, length: 0)) }
        focus()
    }

    public func focus() {
        view.textInputResponder(id: "code").map { _ = window?.makeFirstResponder($0) }
    }

    func completionChanged() {
        highlight()
        publish()
    }

    public func insert(_ template: String, importing library: String? = nil) {
        guard isEditable else { return }
        focus()
        if let library, !library.isEmpty { edit(refreshes: false) { $0.importLibrary(library) } }
        edit(refreshes: false) { $0.insertSnippet(template) }
        refreshHelp()
    }

    public func tokens() -> [LoomCodeToken] { highlighted }

    private func wearTheme() {
        let nearest = theme ?? sequence(first: superview) { $0?.superview }.lazy.compactMap { ($0 as? LoomView)?.theme }.first
        let next = CodeEditorInk(isDark: nearest?.isDark ?? false)
        guard next != ink || theme != nil else { return }
        ink = next
        view.theme = ink.theme()
        publish()
    }

    private func relayout() {
        layoutPlan = CodeLayout(buffer, width: bounds.width - Self.gutter - Self.inset.width * 2, advance: layoutPlan.advance)
    }

    private func highlight() {
        if matches != nil { findMatches(view.runtime.value(of: "query")?.asString ?? "") }
        highlighted = Self.classify(buffer.text, language: language, libraries: completionSource.libraryNames)
        matchBrackets()
    }

    private func matchBrackets() {
        brackets = buffer.matchingBrackets { offset in
            let index = highlighted.firstPosition { NSMaxRange($0.range) > offset }
            guard index < highlighted.count, highlighted[index].range.location <= offset else { return false }
            return [.string, .key, .comment, .interpolation].contains(highlighted[index].kind)
        }
    }

    private func select(keepsGoal: Bool = false, _ change: (inout CodeBuffer) -> Void) {
        change(&buffer)
        if !keepsGoal { goal = nil }
        matchBrackets()
        if let popup, !(popup.list.range.location...NSMaxRange(popup.list.range) + 1).contains(buffer.head) { self.popup = nil }
        revealCaret()
    }

    private func edit(refreshes: Bool = true, _ change: (inout CodeBuffer) -> Void) {
        guard isEditable else { return }
        let before = buffer.text
        change(&buffer)
        goal = nil
        hideHover()
        if buffer.text != before {
            (diagnostics, marks) = ([], CodeDiagnosticMarks([], in: ""))
            relayout()
            highlight()
        } else {
            matchBrackets()
        }
        revealCaret()
        if buffer.text != before { onChange?(buffer.text) }
        if refreshes { refreshCompletion(force: false) }
    }

    private func undo() {
        if !buffer.canUndo, let fallback = fallbackUndoManager { return fallback.undo() }
        hidePopups()
        edit(refreshes: false) { $0.undo() }
    }

    private func redo() {
        if !buffer.canRedo, let fallback = fallbackUndoManager { return fallback.redo() }
        hidePopups()
        edit(refreshes: false) { $0.redo() }
    }

    private func receive(_ name: String, _ values: [Value]) {
        switch name {
        case "key": key(values.first?.asString ?? "", modifiers: Set(values.last?.asList?.compactMap(\.asString) ?? []))
        case "edit": if let record = values.first { entry(record) }
        case "gutter": gutterClicked(values.first?.asDouble ?? 0)
        case "hover": hover(values.first == .bool(true), at: CGPoint(x: values.dropFirst().first?.asDouble ?? 0, y: values.last?.asDouble ?? 0))
        case "pick": pick(values.first?.asInt ?? 0)
        case "scrolled": scrolled()
        case "query":
            findMatches(values.first?.asString ?? "")
            find(forward: true, from: buffer.selection.location)
        case "find", "findKey": findCommand(values.first?.asString ?? "", backward: values.last?.asList?.contains("shift") == true)
        default: break
        }
    }

    private func entry(_ record: Value) {
        guard case let .record(fields) = record else { return }
        let text = fields["text"]?.asString ?? ""
        switch fields["kind"]?.asString {
        case "insert": edit { $0.type(text) }
        case "paste":
            hidePopups()
            edit(refreshes: false) { $0.insert(text) }
        case "set": edit(refreshes: false) { $0.insert(text, replacing: NSRange(location: 0, length: $0.length)) }
        case "select":
            let range = LoomKeyEntry(text: buffer.text, selection: (fields["start"]?.asInt ?? 0)..<max(fields["start"]?.asInt ?? 0, fields["end"]?.asInt ?? 0))
            select { $0.select(range.utf16Range(range.selection)) }
        case "command": command(fields["name"]?.asString ?? "", extending: fields["shift"] == .bool(true))
        case "click", "drag": press(fields)
        case "focus":
            isFocused = fields["focused"] == .bool(true)
            if !isFocused { hidePopups() }
            publish()
        default: break
        }
    }

    private func command(_ name: String, extending: Bool) {
        switch name {
        case "selectAll": select { $0.select(NSRange(location: 0, length: $0.length)) }
        case "cut":
            hidePopups()
            edit(refreshes: false) { $0.insert("") }
        case "deleteBackward": key("delete", modifiers: [])
        case "deleteForward": key("forwardDelete", modifiers: [])
        case "deleteToStart": key("delete", modifiers: ["option"])
        case "deleteToEnd": key("forwardDelete", modifiers: ["option"])
        default: key(name, modifiers: extending ? ["shift"] : [])
        }
    }

    private func key(_ name: String, modifiers: Set<String>) {
        if let popup {
            switch name {
            case "up", "down":
                self.popup?.selected = popup.list.row(from: popup.selected, movingBy: name == "up" ? -1 : 1) ?? 0
                publish()
                return revealCompletion()
            case "return", "tab": return pick(popup.selected)
            case "escape":
                self.popup = nil
                return publish()
            case "delete": break
            default: self.popup = nil
            }
        }
        let extending = modifiers.contains("shift"), far = modifiers.contains("cmd"), word = !far && !modifiers.isDisjoint(with: ["ctrl", "option"])
        switch name {
        case "escape":
            guard helpAnchor != nil else { return view.passEvent() }
            hidePopups()
            publish()
        case "tab" where extending || !isEditable: view.passEvent()
        case "return": edit(refreshes: false) { $0.newline() }
        case "tab": edit(refreshes: false) { $0.indent() }
        case "delete":
            let refreshes = popup != nil
            edit(refreshes: refreshes) { $0.delete(far ? .lineStart : word ? .wordLeft : .left) }
            if !refreshes { refreshHelp() }
        case "forwardDelete": edit(refreshes: false) { $0.delete(far ? .lineEnd : word ? .wordRight : .right) }
        case "left": select { $0.move(far ? .lineStart : word ? .wordLeft : .left, extending: extending) }
        case "right": select { $0.move(far ? .lineEnd : word ? .wordRight : .right, extending: extending) }
        case "home": select { $0.move(word || far ? .start : .lineStart, extending: extending) }
        case "end": select { $0.move(word || far ? .end : .lineEnd, extending: extending) }
        case "up", "down":
            if far { select { $0.move(name == "up" ? .start : .end, extending: extending) } } else { step(name == "up" ? -1 : 1, extending: extending) }
        case "pageUp", "pageDown":
            let page = max(1, Int(bounds.height / CodeLayout.rowHeight) - 1)
            step(name == "pageUp" ? -page : page, extending: extending)
        default: view.passEvent()
        }
    }

    private func step(_ rows: Int, extending: Bool) {
        let caret = caretFrame, x = goal ?? caret.minX, row = Int(caret.minY / CodeLayout.rowHeight) + rows
        select(keepsGoal: true) { buffer in
            if row < 0 { return buffer.move(.start, extending: extending) }
            if row >= layoutPlan.rows.count { return buffer.move(.end, extending: extending) }
            buffer.moveHead(to: layoutPlan.offset(inRow: row, x: x), extending: extending)
        }
        goal = x
    }

    private func takesShortcut(_ event: LoomInputEvent) -> Bool {
        guard isFocused, let window, event.eventWindow === window else { return false }
        let modifiers = event.eventModifiers.intersection([.command, .control, .option, .shift])
        switch (event.keyCode, modifiers) {
        case (1, [.command]), (1, [.control]): onSave?()
        case (3, [.command]), (3, [.control]): openFind()
        case (44, [.command]), (44, [.control]):
            hidePopups()
            edit(refreshes: false) { $0.toggleComment() }
        case (49, [.command]), (49, [.control]): refreshCompletion(force: true)
        case (6, [.command]), (6, [.control]): undo()
        case (6, [.command, .shift]), (6, [.control, .shift]), (16, [.control]), (16, [.command]): redo()
        default: return false
        }
        return true
    }

    private func press(_ fields: LoomRecord) {
        let point = CGPoint(x: (fields["x"]?.asDouble ?? 0) - Double(Self.inset.width), y: (fields["y"]?.asDouble ?? 0) - Double(Self.inset.height))
        let offset = layoutPlan.offset(at: point)
        if fields["kind"]?.asString == "click" {
            hidePopups()
            let clicks = fields["clicks"]?.asInt ?? 1
            if fields["shift"] == .bool(true) {
                dragUnit = nil
                return select { $0.moveHead(to: offset, extending: true) }
            }
            let unit = buffer.unit(clicks: clicks, at: offset)
            dragUnit = clicks > 1 ? (unit, clicks) : nil
            return select { $0.select(unit) }
        }
        guard let dragUnit else { return select { $0.moveHead(to: offset, extending: true) } }
        select { $0.select(NSUnionRange(dragUnit.range, $0.unit(clicks: dragUnit.clicks, at: offset))) }
    }

    private func gutterClicked(_ y: Double) {
        let row = Int((CGFloat(y) - Self.inset.height) / CodeLayout.rowHeight)
        guard layoutPlan.rows.indices.contains(row), marks.lines[layoutPlan.rows[row].line] != nil else { return }
        reveal(line: layoutPlan.rows[row].line, column: 1)
    }

    private func openFind() {
        hidePopups()
        if buffer.selection.length > 0, !buffer.selectedText.contains(where: \.isNewline) { view.runtime.set("query", .string(buffer.selectedText)) }
        findMatches(view.runtime.value(of: "query")?.asString ?? "")
        view.runtime.set("finding", .bool(true))
        publish()
        view.textInputResponder(id: "find.query").map { _ = window?.makeFirstResponder($0) }
    }

    private func findCommand(_ name: String, backward: Bool) {
        switch name {
        case "next", "return": find(forward: !backward, from: backward ? buffer.selection.location : NSMaxRange(buffer.selection))
        case "previous": find(forward: false, from: buffer.selection.location)
        case "close", "escape":
            matches = nil
            view.runtime.set("finding", .bool(false))
            publish()
            focus()
        default: view.passEvent()
        }
    }

    private func findMatches(_ query: String) {
        let text = buffer.text as NSString
        var found: [NSRange] = [], start = 0
        while !query.isEmpty, found.count < Self.maximumMatches {
            let range = text.range(of: query, options: .caseInsensitive, range: NSRange(location: start, length: text.length - start))
            guard range.location != NSNotFound, range.length > 0 else { break }
            found.append(range)
            start = NSMaxRange(range)
        }
        matches = found
    }

    private func find(forward: Bool, from offset: Int) {
        guard let matches, !matches.isEmpty else { return publish() }
        let match = forward ? matches.first { $0.location >= offset } ?? matches[0] : matches.last { $0.location < offset } ?? matches[matches.count - 1]
        select { $0.select(match) }
    }

    private var caretFrame: CGRect { layoutPlan.caret(at: buffer.head, line: buffer.lines.line(forOffset: buffer.head)) }

    private func revealCaret() {
        publish()
        let caret = caretFrame.offsetBy(dx: 0, dy: Self.inset.height), shown = shownArea
        if caret.minY - Self.inset.height < shown.minY {
            scroll(to: caret.minY - Self.inset.height)
        } else if caret.maxY + Self.inset.height > shown.maxY {
            scroll(to: caret.maxY + Self.inset.height - shown.height)
        }
    }

    private func scroll(to y: CGFloat) {
        guard bounds.height > 0 else { return }
        view.scroll(id: "scroll", toOffset: max(0, y), animated: false)
        if !drawnRows.contains(visibleRows) { publish() }
    }

    private func scrolled() {
        guard shownArea.minY != shownOffset else { return }
        shownOffset = shownArea.minY
        let hadPopup = popup != nil || helpAnchor != nil
        hidePopups()
        if hadPopup || !drawnRows.contains(visibleRows) { publish() }
    }

    private var visibleRows: Range<Int> {
        let shown = shownArea, count = layoutPlan.rows.count
        let first = min(count, max(0, Int((shown.minY - Self.inset.height) / CodeLayout.rowHeight)))
        return first..<min(count, max(first, Int((shown.maxY / CodeLayout.rowHeight).rounded(.up))))
    }

    private func hideHover() {
        pendingHover?.cancel()
        hoveredRange = nil
        if helpAnchor?.isSignature == false { hideHelp() }
    }

    private func hideHelp() {
        helpAnchor = nil
        view.runtime.set("help", [])
    }

    private func hidePopups() {
        popup = nil
        hideHover()
        hideHelp()
    }

    private func character(_ offset: Int) -> UInt16? {
        offset >= 0 && offset < buffer.length ? (buffer.text as NSString).character(at: offset) : nil
    }

    private func canComplete(at caret: Int) -> Bool {
        guard language == .loom else { return true }
        guard let scalar = character(caret - 1).flatMap(Unicode.Scalar.init) else { return false }
        return scalar == "." || scalar == "$" || scalar == "\"" || LoomCompletion.isIdentScalar(scalar)
    }

    private func refreshCompletion(force: Bool) {
        popup = nil
        defer { publish() }
        guard isEditable, buffer.selection.length == 0 else { return }
        guard force || canComplete(at: buffer.head) else { return refreshHelp() }
        let (range, items) = completions(buffer.text, cursor: buffer.head)
        let partial = (buffer.text as NSString).substring(with: range), before = character(range.location - 1)
        let isNumber = character(range.location - 2).flatMap(Unicode.Scalar.init)?.properties.numericType != nil
        let triggers = before == 46 && !isNumber || before == 36 || before == 34 && LoomCompletion.isInString(buffer.text, at: buffer.head)
        if items.isEmpty || items.count == 1 && items[0].label == partial || !force && partial.isEmpty && !triggers { return refreshHelp() }
        hideHover()
        hideHelp()
        popup = Popup(list: CompletionList(items: Array(items.prefix(Self.maximumCompletions)), range: range, partial: partial))
    }

    private func pick(_ index: Int) {
        guard let popup, let item = popup.list.item(at: index) else { return }
        let prefix = popup.list.range
        self.popup = nil
        guard buffer.selection.length == 0, buffer.head == NSMaxRange(prefix) else { return publish() }
        let (range, text) = language == .loom ? completion.completionEdit(for: item, in: buffer.text, prefix: prefix) : (prefix, item.insert)
        edit(refreshes: false) { $0.insertSnippet(text, replacing: range) }
        item.retriggerCompletion ? refreshCompletion(force: true) : refreshHelp()
    }

    private func refreshHelp() {
        guard language == .loom, popup == nil, buffer.selection.length == 0,
              let help = LoomCompletion.signatureHelp(buffer.text, cursor: buffer.head, data: indexedCompletion) else {
            if helpAnchor?.isSignature == true { hideHelp() }
            return publish()
        }
        helpAnchor = (buffer.head, true)
        view.runtime.set("help", ink.blocks(help))
        publish()
    }

    private func hover(_ inside: Bool, at point: CGPoint) {
        let offset = inside ? layoutPlan.character(at: CGPoint(x: point.x - Self.inset.width, y: point.y - Self.inset.height)) : nil
        if let offset, let hoveredRange, NSLocationInRange(offset, hoveredRange) { return }
        let wasShown = hoveredRange != nil
        hideHover()
        if wasShown { publish() }
        guard let offset, popup == nil, language == .loom else { return }
        let work = DispatchWorkItem { [weak self] in self?.showDocumentation(at: offset) }
        pendingHover = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverDelay, execute: work)
    }

    func showDocumentation(at offset: Int) {
        guard popup == nil, language == .loom, let (range, doc) = LoomCompletion.documentation(buffer.text, at: offset, data: indexedCompletion) else { return }
        hoveredRange = range
        helpAnchor = (range.location, false)
        view.runtime.set("help", ink.blocks(DocDetail(doc)))
        publish()
    }

    private func publish() {
        let rows = visibleRows
        drawnRows = max(0, rows.lowerBound - Self.overscan)..<min(layoutPlan.rows.count, rows.upperBound + Self.overscan)
        let state = view.runtime
        state.set("width", .double(Double(bounds.width)))
        state.set("height", .double(Double(bounds.height)))
        state.set("contentHeight", .double(Double(contentHeight)))
        state.set("editable", .bool(isEditable))
        state.set("rows", .list(drawnRows.flatMap(pieces(ofRow:))))
        state.set("numbers", .list(drawnRows.compactMap(number(ofRow:))))
        state.set("fills", .list(fills()))
        state.set("boxes", .list(boxes()))
        state.set("waves", .list(popup == nil ? waves() : []))
        let notes = drawnRows.map(decorations(ofRow:))
        state.set("swatches", .list(notes.flatMap(\.swatches)))
        state.set("notes", .list(notes.compactMap(\.note)))
        let caret = caretFrame.offsetBy(dx: origin.x, dy: origin.y)
        let shown: Value = ["x": .double(Double(caret.minX)), "y": .double(Double(caret.minY)), "shown": .bool(isFocused && isEditable && buffer.selection.length == 0)]
        if state.value(of: "caret") != shown {
            state.set("caret", shown)
            state.set("caretMoves", .int((state.value(of: "caretMoves")?.asInt ?? 0) + 1))
        }
        let characters = LoomKeyEntry(text: buffer.text).characterRange(buffer.selection)
        state.set("text", .string(buffer.text))
        state.set("selection", [.int(characters.lowerBound), .int(characters.upperBound)])
        let current = matches?.firstIndex(of: buffer.selection).map { $0 + 1 } ?? 0
        state.set("found", .string(matches.map { $0.isEmpty ? "No matches" : "\(current) of \($0.count)" } ?? ""))
        publishCompletion()
        publishHelp()
        view.updateNow()
    }

    private func pieces(ofRow row: Int) -> [Value] {
        let y = Double(origin.y + CGFloat(row) * CodeLayout.rowHeight)
        return layoutPlan.pieces(ofRow: row).enumerated().map { index, piece in
            ["id": .string("\(row).\(index)"), "x": .double(Double(origin.x + piece.x)), "y": .double(y), "spans": .list(spans(piece.range))]
        }
    }

    private func spans(_ range: Range<Int>) -> [Value] {
        var spans: [Value] = [], start = range.lowerBound
        func add(to end: Int, _ color: String) {
            guard end > start else { return }
            spans.append(["text": .string(layoutPlan.string(start..<end)), "color": .string(color)])
            start = end
        }
        for token in highlighted[highlighted.firstPosition { NSMaxRange($0.range) > range.lowerBound }...] {
            guard token.range.location < range.upperBound else { break }
            add(to: token.range.location, ink.text)
            add(to: min(range.upperBound, NSMaxRange(token.range)), ink.color(token.kind))
        }
        add(to: range.upperBound, ink.text)
        return spans
    }

    private func number(ofRow row: Int) -> Value? {
        let place = layoutPlan.rows[row]
        guard place.isFirst else { return nil }
        let isCurrent = place.line == buffer.lines.line(forOffset: buffer.head), isError = marks.lines[place.line]
        let color = isError.map { ink.diagnostic(isError: $0) } ?? (isCurrent ? "text" : "muted")
        return ["id": .int(place.line), "text": .string("\(place.line)"), "weight": .string(isCurrent ? "semibold" : "regular"), "color": .string(color),
                "y": .double(Double(origin.y + CGFloat(row) * CodeLayout.rowHeight))]
    }

    private func fills() -> [Value] {
        var fills: [Value] = []
        func add(_ rect: CGRect, _ color: String, radius: Double = 0) {
            fills.append(["id": .int(fills.count), "x": .double(Double(rect.minX)), "y": .double(Double(rect.minY)), "w": .double(Double(rect.width)), "h": .double(Double(rect.height)),
                          "color": .string(color), "radius": .double(radius)])
        }
        let accent = EditorDesignPalette.accent(dark: ink.isDark), band = CodeEditorInk.hex(EditorDesignPalette.currentLine(dark: ink.isDark))
        let caret = caretFrame.minY + origin.y, height = CodeLayout.rowHeight
        add(CGRect(x: 0, y: caret, width: Self.gutter - 1, height: height), band)
        add(CGRect(x: 0, y: caret + 1, width: 2.5, height: height - 2), CodeEditorInk.hex(accent))
        if buffer.selection.length == 0 { add(CGRect(x: Self.gutter, y: caret, width: max(0, bounds.width - Self.gutter), height: height), band) }
        for row in drawnRows {
            let place = layoutPlan.rows[row], y = origin.y + CGFloat(row) * height
            if changedLines.contains(place.line) { add(CGRect(x: Self.gutter - 5, y: y, width: 3, height: height), CodeEditorInk.hex(accent)) }
            if place.isFirst, let isError = marks.lines[place.line] { add(CGRect(x: 6, y: y + height / 2 - 3.5, width: 7, height: 7), ink.diagnostic(isError: isError), radius: 3.5) }
        }
        guard !drawnRows.isEmpty else { return fills }
        let shown = layoutPlan.rows[drawnRows.lowerBound].range.lowerBound..<layoutPlan.rows[drawnRows.upperBound - 1].range.upperBound
        for match in matches ?? [] where match.location < shown.upperBound && NSMaxRange(match) > shown.lowerBound {
            for frame in layoutPlan.frames(of: match, from: drawnRows.lowerBound, to: drawnRows.upperBound - 1, spansBreaks: false) {
                add(frame.offsetBy(dx: origin.x, dy: origin.y), CodeEditorInk.hex(0xFFB020, alpha: 0.35), radius: 2)
            }
        }
        for frame in layoutPlan.frames(of: buffer.selection, from: drawnRows.lowerBound, to: drawnRows.upperBound - 1) {
            add(frame.offsetBy(dx: origin.x, dy: origin.y), CodeEditorInk.hex(accent, alpha: ink.isDark ? 0.30 : 0.18))
        }
        return fills
    }

    private func boxes() -> [Value] {
        guard let brackets, !drawnRows.isEmpty else { return [] }
        return [brackets.0, brackets.1].flatMap { offset in
            layoutPlan.frames(of: NSRange(location: offset, length: 1), from: drawnRows.lowerBound, to: drawnRows.upperBound - 1, spansBreaks: false).map { frame in
                let box = frame.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -1, dy: 1)
                return ["id": .int(offset), "x": .double(Double(box.minX)), "y": .double(Double(box.minY)), "w": .double(Double(box.width)), "h": .double(Double(box.height))]
            }
        }
    }

    private func waves() -> [Value] {
        guard !drawnRows.isEmpty else { return [] }
        return marks.marks.enumerated().flatMap { index, mark -> [Value] in
            let range = NSRange(location: mark.range.location, length: max(1, mark.range.length))
            return layoutPlan.frames(of: range, from: drawnRows.lowerBound, to: drawnRows.upperBound - 1, spansBreaks: false).map { frame in
                let steps = max(4, Int((frame.width / 3).rounded(.up)))
                let path = "M0 3" + (1...steps).map { " L\($0 * 3) \($0 % 2 == 0 ? 3 : 0)" }.joined()
                return ["id": .string("\(index).\(Int(frame.minY))"), "x": .double(Double(frame.minX + origin.x)), "y": .double(Double(frame.maxY + origin.y - 3)), "w": .int(steps * 3),
                        "path": .string(path), "color": .string(ink.diagnostic(isError: mark.isError))]
            }
        }
    }

    private func decorations(ofRow row: Int) -> (swatches: [Value], note: Value?) {
        let place = layoutPlan.rows[row]
        guard row + 1 == layoutPlan.rows.count || layoutPlan.rows[row + 1].isFirst else { return ([], nil) }
        let line = layoutPlan.string(buffer.content(ofLineAt: buffer.lines.offset(forLine: place.line)))
        let y = origin.y + CGFloat(row) * CodeLayout.rowHeight
        var x = origin.x + layoutPlan.x(of: place.range.upperBound, in: row) + 12, swatches: [Value] = []
        for token in LoomCodeLineScanner.colorTokens(in: line) {
            guard let color = color(of: token), x + 14 < bounds.width - 12 else { continue }
            swatches.append(["id": .string("\(row).\(swatches.count)"), "x": .double(Double(x)), "y": .double(Double(y + 4)), "color": .string(color)])
            x += 15
        }
        guard popup == nil, let mark = marks.marks.first(where: { $0.line == place.line && $0.isError }) ?? marks.marks.first(where: { $0.line == place.line }),
              x + 48 < bounds.width - 8 else { return (swatches, nil) }
        let note: Value = ["id": .int(row), "x": .double(Double(x)), "y": .double(Double(y + 1.5)), "w": .double(Double(bounds.width - x - 10)), "text": .string((mark.isError ? "⊗ " : "▲ ") + mark.message),
                           "color": .string(ink.diagnostic(isError: mark.isError)), "plate": .string(ink.diagnostic(isError: mark.isError, alpha: ink.isDark ? 0.16 : 0.11)),
                           "border": .string(ink.diagnostic(isError: mark.isError, alpha: ink.isDark ? 0.35 : 0.25))]
        return (swatches, note)
    }

    private func color(of token: LoomCodeInlineColor) -> String? {
        switch token {
        case let .hex(text): return EditorDesignPalette.parseHex(text).map { CodeEditorInk.hex($0) }
        case let .token(name):
            guard let parts = (theme ?? (ink.isDark ? .dark : .light)).colors[name]?.components, parts.count >= 3 else { return nil }
            return CodeEditorInk.hex(red: Double(parts[0]), green: Double(parts[1]), blue: Double(parts[2]), alpha: parts.count > 3 ? Double(parts[3]) : 1)
        }
    }

    private func place(_ popup: EditorPopupLayout, size: CGSize, at offset: Int) -> CGRect {
        let anchor = layoutPlan.caret(at: offset, line: buffer.lines.line(forOffset: offset)).offsetBy(dx: origin.x, dy: origin.y - shownArea.minY)
        func flipped(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height) }
        return flipped(popup.frame(size: size, anchor: flipped(anchor), screen: bounds, parent: bounds))
    }

    private static func record(_ frame: CGRect, list: CGFloat = 0) -> Value {
        ["x": .double(Double(frame.minX)), "y": .double(Double(frame.minY)), "w": .double(Double(frame.width)), "h": .double(Double(frame.height)), "list": .double(Double(list))]
    }

    private func publishCompletion() {
        let state = view.runtime
        guard let popup else {
            state.set("completions", [])
            return state.set("detail", [])
        }
        let list = min(CompletionList.listWidth, bounds.width), full = popup.list.size
        let size = CGSize(width: full.width <= bounds.width ? full.width : list, height: min(full.height, bounds.height))
        state.set("completionFrame", Self.record(place(.completion, size: size, at: popup.list.range.location), list: list))
        state.set("selected", .int(popup.selected))
        state.set("detail", popup.list.item(at: popup.selected)?.doc.map { ink.blocks(DocDetail($0)) } ?? [])
        state.set("completions", .list(popup.list.items.enumerated().map { index, item in
            let row = EditorEntryRow(item, partial: popup.list.partial), runs = row.titleRuns ?? []
            return ["id": .int(index), "label": .string(item.label), "summary": .string(row.summary), "badge": ink.badge(row.badge, row.tint),
                    "title": ink.spans(runs, size: 12), "selectedTitle": ink.spans(runs, size: 12, isSelected: true),
                    "trust": .list(row.trust.map { [ink.badge($0.text, $0.tint, .subtle)] } ?? [])]
        }))
    }

    private func revealCompletion() {
        guard let popup, let scroll = view.element(id: "completions") else { return }
        let top = CGFloat(popup.selected) * CompletionList.rowHeight, height = popup.list.size.height - 8
        let target = min(top, max(scroll.scrollOffset.y, top + CompletionList.rowHeight - height))
        if target != scroll.scrollOffset.y { view.scroll(scroll, toOffset: target, animated: false) }
    }

    private func publishHelp() {
        guard let helpAnchor else { return }
        let state = view.runtime
        var width = EditorPopupLayout.documentationWidth
        if helpAnchor.isSignature, let help = LoomCompletion.signatureHelp(buffer.text, cursor: helpAnchor.offset, data: indexedCompletion) {
            width = EditorPopupLayout.signatureWidth(measured: LoomTextMetrics.width(help.popupRuns.map(\.text).joined(), font: FontSpec(size: 11.5, monospaced: true)))
        }
        width = min(width, bounds.width)
        state.set("helpFrame", Self.record(CGRect(x: 0, y: 0, width: width, height: bounds.height)))
        view.updateNow()
        let fitting = view.element(id: "help.content")?.frame.height ?? 0
        var size = helpAnchor.isSignature ? EditorPopupLayout.signatureSize(width: width, fittingHeight: fitting) : EditorPopupLayout.documentationSize(fittingHeight: fitting)
        size = CGSize(width: width, height: min(size.height, bounds.height))
        state.set("helpFrame", Self.record(place(helpAnchor.isSignature ? .signature : .documentation, size: size, at: helpAnchor.offset)))
    }
}

private extension Array {
    func firstPosition(where matches: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if matches(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
#endif
