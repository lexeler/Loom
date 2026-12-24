import Foundation
import LoomCore

final class FieldTexts {
    enum Key: Hashable {
        case id(String)
        case secret(String)

        var name: String {
            switch self {
            case let .id(name), let .secret(name): return name
            }
        }
    }

    private var kept: [Key: String] = [:]
    private var searches: [SearchDraft] = []

    struct SearchDraft {
        weak var element: Element?
        let row: Value?
        var text: String
        var binding = LoomSearchFieldBinding()
    }

    static func key(_ e: Element) -> Key? {
        let s = e.style
        if !s.secretField.isEmpty { return .secret(s.secretField) }
        return s.binding == nil && s.onChange == nil && !s.id.isEmpty ? .id(s.id) : nil
    }

    static func value(_ text: String, for e: Element) -> String {
        e.kind == .codeField ? LoomCodeEntry.digits(in: text).prefix(Field.limit(e)).map(String.init).joined() : text
    }

    subscript(key: Key) -> String {
        get { kept[key] ?? "" }
        set { kept[key] = newValue }
    }

    private func source(_ e: Element) -> String { Self.key(e).flatMap { kept[$0] } ?? e.style.text }

    func text(_ e: Element) -> String { search(e)?.text ?? source(e) }

    func search(_ e: Element) -> SearchDraft? {
        guard e.kind == .searchField, !Field.secret(e) else { return nil }
        return searches.first { $0.element === e }
    }

    func keepSearch(_ field: Field, in runtime: LoomRuntime) {
        guard let e = field.element, e.kind == .searchField, field.ownsInput, !Field.secret(e),
              !field.edit.text.isEmpty || search(e) != nil, LoomFocusTraversal.isVisible(e, in: runtime, forTab: false) else { return }
        var draft = SearchDraft(element: e, row: LoomLazyAnchor.rowKey(above: e, in: runtime), text: field.edit.text)
        _ = draft.binding.edited(field.synced)
        forgetSearch(e)
        searches.append(draft)
    }

    func forgetSearch(_ e: Element) { searches.removeAll { $0.element === e } }

    func syncSearches(in runtime: LoomRuntime) -> [Element] {
        var closed: [Element] = []
        searches = searches.compactMap { held in
            guard let e = held.element, !Field.secret(e), LoomFocusTraversal.isVisible(e, in: runtime, forTab: false),
                  held.row == LoomLazyAnchor.rowKey(above: e, in: runtime) else { return nil }
            guard e.style.binding != nil || Self.key(e) != nil else { return held }
            var draft = held
            let query = source(e), change = draft.binding.received(query, fieldText: draft.text, state: .focus, isResponder: false)
            if change.replaces { draft.text = query }
            guard change.closes else { return draft }
            closed.append(e)
            return nil
        }
        return closed
    }
}

final class Field {
    weak var element: Element?
    private let texts: FieldTexts
    private let secretName: String
    var ownsInput: Bool { element?.style.secretField == secretName }
    var editor: LoomFieldEditor {
        didSet {
            let old = oldValue.edit, new = editor.edit
            if spot != nil || token != nil, old.anchor != new.anchor || old.caret != new.caret || !old.text.utf16.elementsEqual(new.text.utf16) { (spot, token) = (nil, nil) }
        }
    }
    private(set) var spot: FieldSpot?
    var token: UInt32?
    private(set) var synced: String
    var shift = 0.0
    var scroll = 0.0
    var revealed: [CGSize] = []
    var since: Double
    #if os(Linux) || os(Windows)
    var spelling = FieldSpelling()
    #endif

    init(_ element: Element, texts: FieldTexts = FieldTexts(), session: UInt32, since: Double) {
        self.element = element
        secretName = element.style.secretField
        self.texts = texts
        self.since = since
        let draft = texts.search(element)
        synced = draft?.binding.text ?? (KeyEntry.holds(element) ? "" : texts.text(element))
        editor = LoomFieldEditor(text: draft?.text ?? synced, multiline: Self.takesLines(element), limit: Self.limit(element), sessionID: UInt64(session))
        editor.edit.allow = element.style.allow
    }

    static let kinds: Set<NodeKind> = [.textField, .searchField, .tokenField, .codeField, .keyEntry]
    static func takes(_ e: Element) -> Bool { kinds.contains(e.kind) }
    static func takesKeys(_ e: Element) -> Bool { KeyEntry.holds(e) || e.kind == .codeField }
    static func opens(_ e: Element) -> Bool { !e.style.disabled || takesKeys(e) }
    static func secret(_ e: Element) -> Bool { e.style.secure || !e.style.secretField.isEmpty }
    static func limit(_ e: Element) -> Int { e.kind == .codeField ? max(1, e.style.columns) : max(0, e.style.limit) }
    static func multiline(_ e: Element) -> Bool { e.kind == .textField && e.style.lineLimit > 1 }
    static func wraps(_ e: Element, empty: Bool) -> Bool { multiline(e) || empty && wrapsPlaceholder(e) }
    static func wrapsPlaceholder(_ e: Element) -> Bool { e.kind == .textField && e.style.placeholderLines != 1 && !e.style.placeholder.isEmpty }
    static func takesLines(_ e: Element) -> Bool { multiline(e) && !e.style.secure }
    static let margin = 5.0
    static func bare(_ e: Element) -> Bool { e.kind == .textField && [nil, .token("clear"), .rgba(0)].contains(e.style.background) }
    static func edge(_ e: Element, _ type: Typesetter) -> CGFloat { e.kind == .textField && !multiline(e) ? type.textFieldInset + 2 : 10 }
    static func inset(_ e: Element, _ type: Typesetter) -> CGFloat { max(edge(e, type), e.style.logicalPadding.leading) }

    static func ink(_ e: Element, _ palette: Palette) -> Ink {
        palette.ink(e.effectiveForeground, "text").faded(e.kind == .textField && e.style.disabled ? 0.5 : 1)
    }

    static func prefix(_ e: Element) -> String { affix(e, e.style.prefix) }
    static func suffix(_ e: Element) -> String { affix(e, e.style.suffix) }

    private static func affix(_ e: Element, _ text: String) -> String {
        guard e.kind == .textField, !e.style.secure else { return "" }
        return multiline(e) ? text : LoomSingleLine.flattened(text)
    }

    static func block(_ e: Element, _ type: Typesetter, width: CGFloat, text: String? = nil) -> TextBlock {
        let s = e.style
        var shown = text ?? s.text
        if s.secure { shown = String(repeating: "•", count: shown.count) }
        shown = prefix(e) + shown
        let suffix = shown.isEmpty ? "" : suffix(e), hint = type.palette.ink(s.tint, "secondary")
        let ink = shown.isEmpty ? hint : ink(e, type.palette)
        let label = shown.isEmpty ? TokenList.hint(e) : shown, face = TokenList.face(e, type.palette)
        let wraps = wraps(e, empty: shown.isEmpty)
        let limit = !wraps ? 1 : !shown.isEmpty ? 0 : wrapsPlaceholder(e) ? s.placeholderLines : s.lineLimit
        var spans = [Span(text: label.isEmpty ? "\u{200b}" : label, face: face, ink: ink, kern: s.secure && !shown.isEmpty ? SecretDots(face).kern : 0)]
        if !suffix.isEmpty { spans.append(Span(text: suffix, face: face, ink: hint)) }
        return type.block(Typesetter.Key(spans: spans, width: wraps ? Double(max(1, width)) : .infinity, limit: limit, truncation: wraps ? .end : .clip,
                                         editing: multiline(e) && !shown.isEmpty, inField: e.kind == .textField))
    }

    var edit: LoomTextEdit {
        get { editor.edit }
        set { editor.edit = newValue }
    }

    private var hidesWords: Bool { element?.style.secure == true }

    func word(at offset: Int) -> Range<Int> {
        if hidesWords { return 0..<edit.length }
        let run = edit.word(at: offset), words = Self.words(in: edit, run)
        return words.first { offset < $0.upperBound } ?? words.last ?? run
    }

    private static func words(in edit: LoomTextEdit, _ run: Range<Int>) -> [Range<Int>] {
        let text = edit[run], units = Array(text.utf16)
        guard isWrittenWithoutSpaces(text), !units.contains(where: { (0xAC00...0xD7A3).contains($0) }) else { return [run] }
        let ends = HostTextShaper.breaks(in: text).filter { end in end == units.count || !(units[end - 1...end].allSatisfy { (0x30A0...0x30FF).contains($0) }) }
        return zip([0] + ends, ends).map { run.lowerBound + $0..<run.lowerBound + $1 }
    }

    private static func isWrittenWithoutSpaces(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0xE00...0xEFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: return true
            default: return false
            }
        }
    }

    func unit(_ clicks: Int, at offset: Int) -> Range<Int> {
        guard clicks > 2 else { return word(at: offset) }
        guard edit.multiline, !hidesWords else { return 0..<edit.length }
        let range = (edit.text as NSString).paragraphRange(for: NSRange(location: min(offset, edit.length), length: 0))
        return range.location..<NSMaxRange(range)
    }

    func word(from offset: Int, forward: Bool) -> Int {
        if hidesWords { return forward ? edit.length : 0 }
        let edge = edit.word(from: offset, forward: forward)
        guard Self.isWrittenWithoutSpaces(edit.text) else { return edge }
        let words = Self.words(in: edit, edit.word(at: forward ? max(offset, edge - 1) : edge))
        return (forward ? words.first { $0.upperBound > offset }?.upperBound : words.last { $0.lowerBound < offset }?.lowerBound) ?? edge
    }

    func place(_ spot: FieldSpot, extending: Bool = false) {
        edit.place(spot.offset, extending: extending)
        self.spot = edit.caret == spot.offset ? spot : nil
        token = nil
    }

    func whole(_ spot: FieldSpot) -> FieldSpot { FieldSpot(offset: edit.character(at: spot.offset), line: spot.line) }

    var session: UInt32 { UInt32(truncatingIfNeeded: editor.sessionID) }

    func sync() -> Bool {
        guard let element, !KeyEntry.holds(element) else { return false }
        edit.limit = Self.limit(element)
        edit.multiline = Self.takesLines(element)
        edit.allow = element.style.allow
        guard FieldTexts.key(element) != nil || element.style.binding != nil && edit.marked == nil else { return false }
        return sync(text: texts.text(element))
    }

    private func matchesSyncedText(_ text: String) -> Bool {
        if let element, FieldTexts.key(element) != nil {
            return text.utf16.elementsEqual(synced.utf16)
        }
        return text == synced
    }

    func sync(text: String) -> Bool {
        guard !matchesSyncedText(text) else { return false }
        synced = text
        let caret = LoomFieldCaret.location(after: text, replacing: edit.text, caret: edit.selection)
        let changed = editor.reset(text: synced).anyChange
        if changed { edit.place(caret) }
        return changed
    }

    func unsaved() -> String? {
        guard edit.marked == nil || edit.allow.isEmpty && (edit.limit <= 0 || edit.text.count <= edit.limit) else { return nil }
        let text = element?.kind == .searchField ? LoomSearchFieldText.query(edit.text) : edit.text
        guard !matchesSyncedText(text) else { return nil }
        synced = text
        return synced
    }
}

struct SecretDots {
    let diameter: Double
    let kern: Double
    let rise: Double

    init(_ face: Face) {
        let boldness = (face.weight - 400) / 300
        diameter = face.size * (0.426 + 0.065 * boldness)
        kern = face.size * (0.159 + 0.03 * boldness)
        rise = face.size * 0.3525
    }
}

struct FieldSpot {
    var offset: Int
    var line: Int
    var column: Double?
}

struct FieldLayout {
    let block: TextBlock
    let area: CGRect
    let clip: CGRect
    let textWidth: Double
    let left: Double
    let top: Double
    let align: Align
    let overflow: Double
    let search: SearchLayout?
    private let spot: FieldSpot?
    let edit: LoomTextEdit
    private let secure: Bool
    private let wraps: Bool
    private let mirrored: Bool
    private let prefix: Int
    private let hasSuffix: Bool

    init(_ e: Element, _ type: Typesetter, field: Field?, texts: FieldTexts) {
        let inset = Field.inset(e, type), edge = Field.edge(e, type), multiline = Field.multiline(e)
        edit = field?.edit ?? LoomTextEdit(texts.text(e))
        prefix = Field.prefix(e).utf8.count
        hasSuffix = !Field.suffix(e).isEmpty
        let wrapped = Field.wraps(e, empty: edit.text.isEmpty && prefix == 0)
        let plain = CGRect(x: e.rightToLeft ? edge : inset, y: 0, width: max(0, e.frame.width - edge - inset), height: e.frame.height)
        mirrored = e.rightToLeft && !multiline && (e.kind == .searchField || e.kind == .tokenField || e.style.textAlign == .end)
        block = Field.block(e, type, width: plain.width, text: edit.text)
        search = e.kind == .searchField ? SearchLayout(e, block: block, images: type.images, focused: field != nil || texts.search(e) != nil, hasText: !edit.text.isEmpty) : nil
        area = search?.area ?? (e.kind == .tokenField ? type.tokens(e).area(e) : plain)
        overflow = multiline ? max(0, Double(block.size.height - area.height) + Field.margin * 2) : 0
        let rounding = e.kind == .textField ? type.fieldLine(block.layout.face).rounding : 0
        top = multiline ? Field.margin - min(overflow, field?.scroll ?? 0) : Double(area.minY) + Double(area.height - block.size.height - rounding) / 2
        clip = multiline ? area.insetBy(dx: 0, dy: min(CGFloat(Field.margin), area.height / 2)) : area
        spot = field?.spot
        textWidth = max(Double(block.size.width), multiline ? 0 : block.x(0, block.end(0)))
        left = Double(area.minX) + (mirrored ? max(0, Double(area.width) - textWidth - 1) : 0) - (field?.shift ?? 0)
        align = multiline ? e.style.textAlign : .start
        secure = e.style.secure
        wraps = wrapped
    }

    var sizes: [CGSize] { [area.size, CGSize(width: textWidth, height: Double(block.size.height))] }

    private var showsHint: Bool { edit.text.isEmpty && prefix == 0 }

    private func byte(_ offset: Int) -> Int { secure ? edit.characters(before: offset) * 3 : prefix + edit.bytes(before: offset) }

    private func offset(byte: Int) -> Int { secure ? edit.offset(character: byte / 3) : edit.offset(byte: byte - prefix) }

    func lead(_ line: Int) -> Double { left + block.lead(line, width: Double(area.width), align: align) }

    private func line(_ offset: Int, _ byte: Int) -> Int {
        if let spot, spot.offset == offset, spot.line < block.lines, block.start(spot.line) <= byte, byte <= block.end(spot.line) { return spot.line }
        return (0..<block.lines).last { block.start($0) <= byte } ?? 0
    }

    func secrets(_ line: Int) -> Range<Int> {
        let lead = lead(line), start = block.start(line), end = block.end(line)
        let edges = [clip.minX, clip.maxX].map { block.byte(line, Double($0) - lead) / 3 * 3 }
        let first = max(start, min(edges[0], edges[1]) - 3), last = min(end, max(edges[0], edges[1]) + 6)
        return first..<max(first, last)
    }

    var dots: [CGRect] {
        guard secure, !edit.text.isEmpty else { return [] }
        let dots = SecretDots(block.layout.face), size = CGFloat(dots.diameter)
        return (0..<block.lines).flatMap { line -> [CGRect] in
            let y = CGFloat(top + block.baselines[line] - dots.rise) - size / 2
            guard y < clip.maxY, y + size > clip.minY else { return [] }
            let lead = lead(line), shown = secrets(line)
            return stride(from: shown.lowerBound, to: shown.upperBound, by: 3).compactMap { byte in
                let x = lead + (block.x(line, byte) + block.x(line, byte + 3)) / 2
                let dot = CGRect(x: CGFloat(x) - size / 2, y: y, width: size, height: size)
                return dot.intersects(clip) ? dot : nil
            }
        }
    }

    func caret(_ offset: Int) -> CGRect {
        let byte = byte(offset)
        let line = line(offset, byte)
        let baseline = block.baselines.indices.contains(line) ? block.baselines[line] : 0
        let x = showsHint && (mirrored || align == .end) ? Double(area.maxX) - 1 : lead(line) + block.x(line, byte)
        return CGRect(x: !wraps ? x : min(x, max(left, Double(area.maxX) - 1)), y: top + baseline - block.ascent, width: 1, height: block.ascent + block.descent)
    }

    func reach(_ offset: Int) -> ClosedRange<Double> {
        let x = Double(caret(offset).minX) - left
        let edge = offset == 0 && prefix > 0 ? 0 : offset == edit.length && hasSuffix ? block.end(0) : nil
        guard !wraps, !showsHint, let edge else { return x...x }
        let end = lead(0) - left + block.x(0, edge)
        return abs(end - x) + 2 <= Double(area.width) ? min(x, end)...max(x, end) : x...x
    }

    func rects(_ range: Range<Int>) -> [CGRect] {
        guard !range.isEmpty, !edit.text.isEmpty else { return [] }
        return block.rects(byte(range.lowerBound), byte(range.upperBound)) { CGPoint(x: lead($0), y: top) }
    }

    func spot(_ p: CGPoint) -> FieldSpot {
        spot(max(0, min(block.lines - 1, Int((Double(p.y) - top) / max(1, block.height)))), x: Double(p.x))
    }

    private func spot(_ line: Int, x: Double) -> FieldSpot {
        guard !edit.text.isEmpty else { return FieldSpot(offset: 0, line: 0) }
        let byte = block.byte(line, x - lead(line))
        return FieldSpot(offset: secure ? offset(byte: byte) : edit.character(at: offset(byte: byte)), line: line)
    }

    func character(under p: CGPoint) -> Int {
        let found = spot(p), offset = found.offset, line = found.line
        guard offset > 0 else { return 0 }
        let before = edit.before(offset), start = byte(before), end = byte(offset)
        guard start >= block.start(line) else { return offset }
        if line + 1 < block.lines, end >= block.start(line + 1) { return before }
        return block.covers(line, start..<end, Double(p.x) - lead(line)) ? before : offset
    }

    func isRightToLeft(at offset: Int) -> Bool { !edit.text.isEmpty && !secure && block.isRightToLeft(line(offset, byte(offset))) }

    func edge(_ offset: Int, end: Bool) -> FieldSpot {
        guard block.lines > 1 else { return FieldSpot(offset: end ? edit.length : 0, line: 0) }
        let line = line(offset, byte(offset))
        return FieldSpot(offset: self.offset(byte: end ? block.end(line) : block.start(line)), line: line)
    }

    func step(_ offset: Int, lines: Int) -> FieldSpot {
        let last = max(0, block.lines - 1), line = edit.text.isEmpty ? 0 : line(offset, byte(offset))
        let target = max(0, min(last, line + lines))
        guard target != line else { return FieldSpot(offset: lines < 0 ? 0 : edit.length, line: line) }
        let column = spot.flatMap { $0.offset == offset ? $0.column : nil } ?? Double(caret(offset).minX)
        var found = spot(target, x: column)
        found.column = column
        return found
    }

    var page: Int { max(1, Int((Double(area.height) - Field.margin * 2) / max(1, block.height)) - 1) }
}
