import Foundation

public struct LoomRun: Hashable {
    @usableFromInline final class QuoteBox: Hashable {
        @usableFromInline var value: LoomQuote
        @usableFromInline init(_ value: LoomQuote) { self.value = value }
        @usableFromInline static func == (a: QuoteBox, b: QuoteBox) -> Bool { a === b || a.value == b.value }
        @usableFromInline func hash(into h: inout Hasher) { h.combine(value) }
    }

    @usableFromInline final class Rare: Hashable {
        @usableFromInline var customWeight: String? = nil
        @usableFromInline var color: ColorRef? = nil
        @usableFromInline var background: ColorRef? = nil
        @usableFromInline var link: String? = nil
        @usableFromInline var emoji: String? = nil
        @usableFromInline var image: String? = nil
        @usableFromInline var quote: QuoteBox? = nil
        @usableFromInline var backgroundPadding: Double? = nil
        @usableFromInline var style: String? = nil
        @usableFromInline var fontName: String? = nil
        @usableFromInline var kern: Double? = nil

        @usableFromInline init() {}
        @usableFromInline init(copy o: Rare) {
            customWeight = o.customWeight
            color = o.color
            background = o.background
            link = o.link
            emoji = o.emoji
            image = o.image
            quote = o.quote
            backgroundPadding = o.backgroundPadding
            style = o.style
            fontName = o.fontName
            kern = o.kern
        }

        @usableFromInline var isDefault: Bool {
            customWeight == nil && color == nil && background == nil && link == nil && emoji == nil && image == nil && quote == nil && backgroundPadding == nil && style == nil && fontName == nil && kern == nil
        }

        private static func sameLink(_ a: String?, _ b: String?) -> Bool {
            switch (a, b) {
            case let (a?, b?): return LoomText.identical(a, b)
            case (nil, nil): return true
            default: return false
            }
        }

        @usableFromInline static func == (a: Rare, b: Rare) -> Bool {
            a === b || (a.customWeight == b.customWeight && a.color == b.color && a.background == b.background && sameLink(a.link, b.link) && a.emoji == b.emoji && a.image == b.image && a.quote == b.quote && a.backgroundPadding == b.backgroundPadding && a.style == b.style && a.fontName == b.fontName && a.kern == b.kern)
        }

        @usableFromInline func hash(into h: inout Hasher) {
            h.combine(customWeight)
            h.combine(color)
            h.combine(background)
            h.combine(link?.utf8.count)
            if let link { for byte in link.utf8 { h.combine(byte) } }
            h.combine(emoji)
            h.combine(image)
            h.combine(quote)
            h.combine(backgroundPadding)
            h.combine(style)
            h.combine(fontName)
            h.combine(kern)
        }
    }

    private static let bitItalic: UInt32 = 1 << 0
    private static let bitMono: UInt32 = 1 << 1
    private static let bitRounded: UInt32 = 1 << 2
    private static let bitBadge: UInt32 = 1 << 3
    private static let bitBlock: UInt32 = 1 << 4
    private static let bitStrike: UInt32 = 1 << 5
    private static let bitUnderline: UInt32 = 1 << 6
    private static let bitCode: UInt32 = 1 << 7
    private static let bitSpoiler: UInt32 = 1 << 8
    private static let bitRGBAColor: UInt32 = 1 << 9
    private static let bitHasSize: UInt32 = 1 << 10
    private static let bitPill: UInt32 = 1 << 11
    private static let weightShift: UInt32 = 12
    private static let weightMask: UInt32 = 0xF << 12

    private var _location: Int32
    private var _length: Int32
    @usableFromInline var flags: UInt32 = 0
    @usableFromInline var rgbaColor: UInt32 = 0
    @usableFromInline var sizeRaw: Double = 0
    @usableFromInline var rare: Rare? = nil

    public var location: Int {
        get { Int(_location) }
        set { _location = Int32(clamping: newValue) }
    }

    public var length: Int {
        get { Int(_length) }
        set { _length = Int32(clamping: newValue) }
    }

    @inline(__always)
    private mutating func mutateRare(_ f: (Rare) -> Void) {
        guard rare != nil else {
            let fresh = Rare()
            rare = fresh
            f(fresh)
            return
        }
        if !isKnownUniquelyReferenced(&rare), let existing = rare {
            let copy = Rare(copy: existing)
            rare = copy
            f(copy)
            return
        }
        if let existing = rare {
            f(existing)
        }
    }

    @inline(__always)
    private mutating func setFlag(_ bit: UInt32, _ value: Bool) {
        if value { flags |= bit } else { flags &= ~bit }
    }

    public var weight: String? {
        get {
            switch (flags & Self.weightMask) >> Self.weightShift {
            case 0: return nil
            case 1: return "regular"
            case 2: return "medium"
            case 3: return "semibold"
            case 4: return "bold"
            case 5: return "heavy"
            case 6: return "black"
            case 7: return "light"
            case 8: return "thin"
            case 9: return "ultralight"
            default: return rare?.customWeight
            }
        }
        set {
            guard let v = newValue else {
                flags &= ~Self.weightMask
                if rare?.customWeight != nil { mutateRare { $0.customWeight = nil } }
                return
            }
            let code: UInt32
            switch v {
            case "regular": code = 1
            case "medium": code = 2
            case "semibold": code = 3
            case "bold": code = 4
            case "heavy": code = 5
            case "black": code = 6
            case "light": code = 7
            case "thin": code = 8
            case "ultralight": code = 9
            default: code = 15
            }
            flags = (flags & ~Self.weightMask) | (code << Self.weightShift)
            if code == 15 {
                mutateRare { $0.customWeight = v }
            } else if rare?.customWeight != nil {
                mutateRare { $0.customWeight = nil }
            }
        }
    }
    public var italic: Bool {
        get { flags & Self.bitItalic != 0 }
        set { setFlag(Self.bitItalic, newValue) }
    }
    public var mono: Bool {
        get { flags & Self.bitMono != 0 }
        set { setFlag(Self.bitMono, newValue) }
    }
    public var rounded: Bool {
        get { flags & Self.bitRounded != 0 }
        set { setFlag(Self.bitRounded, newValue) }
    }
    public var size: Double? {
        get { flags & Self.bitHasSize != 0 ? sizeRaw : nil }
        set {
            if let v = newValue {
                sizeRaw = v == 0 ? 0 : v
                flags |= Self.bitHasSize
            } else {
                sizeRaw = 0
                flags &= ~Self.bitHasSize
            }
        }
    }
    public var color: ColorRef? {
        get {
            if flags & Self.bitRGBAColor != 0 { return .rgba(rgbaColor) }
            return rare?.color
        }
        set {
            if case let .rgba(v)? = newValue {
                flags |= Self.bitRGBAColor
                rgbaColor = v
                if rare?.color != nil { mutateRare { $0.color = nil } }
            } else {
                flags &= ~Self.bitRGBAColor
                rgbaColor = 0
                if newValue == nil && rare == nil { return }
                mutateRare { $0.color = newValue }
            }
        }
    }
    public var background: ColorRef? {
        get { rare?.background }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.background = newValue } }
    }
    public var backgroundPadding: Double? {
        get { rare?.backgroundPadding }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.backgroundPadding = newValue } }
    }
    public var fontName: String? {
        get { rare?.fontName }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.fontName = newValue } }
    }
    public var kern: Double? {
        get { rare?.kern }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.kern = newValue } }
    }
    public var badge: Bool {
        get { flags & Self.bitBadge != 0 }
        set { setFlag(Self.bitBadge, newValue) }
    }
    public var block: Bool {
        get { flags & Self.bitBlock != 0 }
        set { setFlag(Self.bitBlock, newValue) }
    }
    public var pill: Bool {
        get { flags & Self.bitPill != 0 }
        set { setFlag(Self.bitPill, newValue) }
    }
    public var strike: Bool {
        get { flags & Self.bitStrike != 0 }
        set { setFlag(Self.bitStrike, newValue) }
    }
    public var underline: Bool {
        get { flags & Self.bitUnderline != 0 }
        set { setFlag(Self.bitUnderline, newValue) }
    }
    public var link: String? {
        get { rare?.link }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.link = newValue } }
    }
    public var code: Bool {
        get { flags & Self.bitCode != 0 }
        set { setFlag(Self.bitCode, newValue) }
    }
    public var spoiler: Bool {
        get { flags & Self.bitSpoiler != 0 }
        set { setFlag(Self.bitSpoiler, newValue) }
    }
    public var emoji: String? {
        get { rare?.emoji }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.emoji = newValue } }
    }
    public var image: String? {
        get { rare?.image }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.image = newValue } }
    }
    public var style: String? {
        get { rare?.style }
        set { if newValue == nil && rare == nil { return }; mutateRare { $0.style = newValue } }
    }
    public var quote: LoomQuote? {
        get { rare?.quote?.value }
        set {
            if newValue == nil && rare == nil { return }
            mutateRare { $0.quote = newValue.map(QuoteBox.init) }
        }
    }

    public init(location: Int, length: Int) {
        self._location = Int32(clamping: location)
        self._length = Int32(clamping: length)
    }

    public var range: NSRange { NSRange(location: Int(_location), length: Int(_length)) }

    public var isPlain: Bool {
        flags == 0 && (rare?.isDefault ?? true)
    }

    private static func sameRare(_ a: Rare?, _ b: Rare?) -> Bool {
        if a === b { return true }
        switch (a, b) {
        case let (x?, y?): return x == y
        case let (x?, nil): return x.isDefault
        case let (nil, y?): return y.isDefault
        case (nil, nil): return true
        }
    }

    var attributeBytes: Int {
        guard let rare else { return 0 }
        var bytes = 0
        func add(_ text: String?) { bytes += text?.utf8.count ?? 0 }
        add(rare.customWeight)
        add(rare.link)
        add(rare.emoji)
        add(rare.image)
        add(rare.style)
        add(rare.fontName)
        if let quote = rare.quote?.value {
            add(quote.id)
            add(quote.icon)
            add(quote.header)
            add(quote.link)
        }
        return bytes
    }

    func sameStyle(_ o: LoomRun) -> Bool {
        flags == o.flags && sizeRaw == o.sizeRaw && rgbaColor == o.rgbaColor && LoomRun.sameRare(rare, o.rare)
    }

    public static func == (a: LoomRun, b: LoomRun) -> Bool {
        a._location == b._location && a._length == b._length && a.flags == b.flags && a.sizeRaw == b.sizeRaw && a.rgbaColor == b.rgbaColor && LoomRun.sameRare(a.rare, b.rare)
    }

    public func hash(into h: inout Hasher) {
        h.combine(_location)
        h.combine(_length)
        h.combine(flags)
        h.combine(sizeRaw)
        h.combine(rgbaColor)
        if let r = rare, !r.isDefault { h.combine(r) }
    }
}

public struct LoomQuote: Hashable {
    public var id: String
    public var color: ColorRef
    public var secondary: ColorRef? = nil
    public var tertiary: ColorRef? = nil
    public var icon: String? = nil
    public var space: Double = 4
    public var code = false
    public var header: String? = nil
    public var link: String? = nil
    public var collapsible = false

    public init(id: String, color: ColorRef) {
        self.id = id
        self.color = color
    }

    public static func parse(_ v: Value?) -> LoomQuote? {
        guard case let .record(r)? = v else { return nil }
        var q = LoomQuote(id: r["id"].map { $0.text } ?? "", color: r["color"].flatMap { ColorRef($0) } ?? .token("accent"))
        q.secondary = r["secondary"].flatMap { $0 == .null ? nil : ColorRef($0) }
        q.tertiary = r["tertiary"].flatMap { $0 == .null ? nil : ColorRef($0) }
        if let i = r["icon"], i != .null, !i.text.isEmpty { q.icon = i.text }
        if let sp = r["space"]?.asDouble, sp.isFinite { q.space = Swift.max(0, Swift.min(40, sp)) }
        q.code = r["code"]?.isTruthy == true
        if let h = r["header"], h != .null { q.header = String(h.text.prefix(256)) }
        if let l = r["link"], l != .null, !l.text.isEmpty { q.link = l.text }
        q.collapsible = r["collapsible"]?.isTruthy == true
        return q
    }
}

public struct LoomRichText: Hashable {
    public var string: String
    public var runs: [LoomRun]

    public init(string: String, runs: [LoomRun]) {
        self.string = string
        self.runs = runs
    }

    public func slice(_ range: NSRange) -> LoomRichText? {
        let source = string as NSString
        guard range.location >= 0, range.location <= source.length, range.length > 0,
              range.length <= source.length - range.location, source.rangeOfComposedCharacterSequences(for: range) == range else { return nil }
        let selected = runs.compactMap { run -> LoomRun? in
            guard run.location >= 0, run.length > 0 else { return nil }
            let intersection = NSIntersectionRange(range, run.range)
            guard intersection.length > 0 else { return nil }
            var part = run
            part.location = intersection.location - range.location
            part.length = intersection.length
            return part
        }
        return LoomRichText(string: source.substring(with: range), runs: selected)
    }

    public var links: [(range: NSRange, target: String)] {
        let length = string.utf16.count
        var links: [(range: NSRange, target: String)] = []
        for run in runs {
            guard let target = run.link, run.location >= 0, run.length > 0, run.length <= length - run.location else { continue }
            LoomMarkdown.appendLink(target, range: run.range, to: &links)
        }
        return links
    }

    public var emojis: [(range: NSRange, id: String)] {
        runs.compactMap { r in r.emoji.map { (r.range, $0) } }
    }

    public var images: [(range: NSRange, name: String)] {
        runs.compactMap { r in r.image.map { (r.range, $0) } }
    }

    public var quotes: [(range: NSRange, quote: LoomQuote)] {
        var out: [(range: NSRange, quote: LoomQuote)] = []
        for r in runs {
            guard let q = r.quote else { continue }
            if let last = out.last, last.quote == q, NSMaxRange(last.range) == r.location { out[out.count - 1].range.length += r.length } else { out.append((r.range, q)) }
        }
        return out
    }

    public var spoilers: [NSRange] {
        var out: [NSRange] = []
        for r in runs where r.spoiler {
            if let last = out.last, NSMaxRange(last) == r.location { out[out.count - 1].length += r.length } else { out.append(r.range) }
        }
        return out
    }
}

public final class LoomParsedSpans: Hashable {
    public let string: String
    private let storedRuns: [LoomRun]?
    private let flags: UInt8
    public let cachedHash: Int

    private static let flagEmoji: UInt8 = 1 << 0
    private static let flagSpoiler: UInt8 = 1 << 1
    private static let flagUnderline: UInt8 = 1 << 2
    private static let flagPlain: UInt8 = 1 << 3
    private static let flagEmpty: UInt8 = 1 << 4

    public static let empty = LoomParsedSpans(plain: "")

    public init(plain string: String) {
        self.string = string
        self.storedRuns = nil
        let empty = string.isEmpty
        self.flags = Self.flagPlain | (empty ? Self.flagEmpty : 0)
        var h = Hasher()
        h.combine(string)
        h.combine(empty ? 0 : 1)
        self.cachedHash = h.finalize()
    }

    public init(_ rich: LoomRichText) {
        self.string = rich.string
        if rich.runs.isEmpty {
            self.storedRuns = nil
            self.flags = Self.flagPlain | Self.flagEmpty
            var h = Hasher()
            h.combine(rich.string)
            h.combine(0)
            self.cachedHash = h.finalize()
            return
        }
        if rich.runs.count == 1, rich.runs[0].isPlain, rich.runs[0].location == 0, rich.runs[0].length == rich.string.utf16.count {
            self.storedRuns = nil
            self.flags = Self.flagPlain
            var h = Hasher()
            h.combine(rich.string)
            h.combine(1)
            self.cachedHash = h.finalize()
            return
        }
        self.storedRuns = rich.runs
        var f: UInt8 = 0
        for r in rich.runs {
            if r.emoji != nil { f |= Self.flagEmoji }
            if r.spoiler { f |= Self.flagSpoiler }
            if r.underline { f |= Self.flagUnderline }
        }
        self.flags = f
        var h = Hasher()
        h.combine(rich.string)
        h.combine(rich.runs)
        self.cachedHash = h.finalize()
    }

    public var isPlain: Bool { flags & Self.flagPlain != 0 }
    public var isEmpty: Bool { flags & Self.flagEmpty != 0 }
    public var hasEmoji: Bool { flags & Self.flagEmoji != 0 }
    public var hasSpoiler: Bool { flags & Self.flagSpoiler != 0 }
    public var hasUnderline: Bool { flags & Self.flagUnderline != 0 }
    public var count: Int { storedRuns?.count ?? (isEmpty ? 0 : 1) }

    public var rich: LoomRichText {
        if let runs = storedRuns { return LoomRichText(string: string, runs: runs) }
        if isEmpty { return LoomRichText(string: string, runs: []) }
        return LoomRichText(string: string, runs: [LoomRun(location: 0, length: string.utf16.count)])
    }

    public func asValueList() -> Value {
        if isEmpty { return .list([]) }
        if storedRuns == nil { return .list([.record(["text": .string(string)])]) }
        let rich = self.rich
        let ns = rich.string as NSString
        var items: [Value] = []
        items.reserveCapacity(rich.runs.count)
        for run in rich.runs where NSMaxRange(run.range) <= ns.length {
            var d: [String: Value] = ["text": .string(ns.substring(with: run.range))]
            if let w = run.weight { d["weight"] = .string(w) }
            if run.italic { d["italic"] = .bool(true) }
            if run.mono { d["mono"] = .bool(true) }
            if run.rounded { d["rounded"] = .bool(true) }
            if run.code { d["code"] = .bool(true) }
            if let s = run.size { d["size"] = .double(s) }
            if let c = run.color { d["color"] = .string(c.string) }
            if let bg = run.background { d["background"] = .string(bg.string) }
            if let pad = run.backgroundPadding { d["backgroundPadding"] = .double(pad) }
            if let name = run.fontName { d["name"] = .string(name) }
            if let kern = run.kern { d["kern"] = .double(kern) }
            if run.badge { d["badge"] = .bool(true) }
            if run.block { d["block"] = .bool(true) }
            if run.pill { d["pill"] = .bool(true) }
            if run.strike { d["strike"] = .bool(true) }
            if run.underline { d["underline"] = .bool(true) }
            if let l = run.link { d["link"] = .string(l) }
            if run.spoiler { d["spoiler"] = .bool(true) }
            if let e = run.emoji { d["emoji"] = .string(e) }
            if let i = run.image { d["image"] = .string(i) }
            if let st = run.style { d["style"] = .string(st) }
            if let q = run.quote {
                var qr: [String: Value] = ["id": .string(q.id), "color": .string(q.color.string), "space": .double(q.space)]
                if let s = q.secondary { qr["secondary"] = .string(s.string) }
                if let t = q.tertiary { qr["tertiary"] = .string(t.string) }
                if let icon = q.icon { qr["icon"] = .string(icon) }
                if q.code { qr["code"] = .bool(true) }
                if q.collapsible { qr["collapsible"] = .bool(true) }
                if let header = q.header { qr["header"] = .string(header) }
                if let link = q.link { qr["link"] = .string(link) }
                d["quote"] = .record(qr)
            }
            items.append(.record(d))
        }
        return .list(items)
    }

    public static func == (a: LoomParsedSpans, b: LoomParsedSpans) -> Bool {
        if a === b { return true }
        guard a.cachedHash == b.cachedHash && a.flags == b.flags && a.string == b.string else { return false }
        return a.storedRuns == b.storedRuns
    }

    public func hash(into h: inout Hasher) {
        h.combine(cachedHash)
    }
}

public enum LoomSpans {
    public static let maxSpans = 512

    public static func hasSpoiler(_ v: Value) -> Bool {
        if case let .spans(s) = v { return s.hasSpoiler }
        guard case let .list(items) = v else { return false }
        for item in items.prefix(maxSpans) {
            if case let .record(r) = item, r["spoiler"]?.isTruthy == true { return true }
        }
        return false
    }

    public static func hasEmoji(_ v: Value) -> Bool {
        if case let .spans(s) = v { return s.hasEmoji }
        guard case let .list(items) = v else { return false }
        for item in items.prefix(maxSpans) {
            if case let .record(r) = item, let e = r["emoji"], e != .null { return true }
        }
        return false
    }

    public static func hasUnderline(_ v: Value) -> Bool {
        if case let .spans(s) = v { return s.hasUnderline }
        guard case let .list(items) = v else { return false }
        for item in items.prefix(maxSpans) {
            if case let .record(r) = item, r["underline"]?.isTruthy == true { return true }
        }
        return false
    }

    public static func plainText(_ v: Value) -> String {
        if case let .spans(s) = v { return s.string }
        guard case let .list(items) = v else { return "" }
        if items.count == 1 { return text(items[0]) }
        var out = ""
        for item in items.prefix(maxSpans) { out += text(item) }
        return out
    }

    public static func plainUTF16Count(_ v: Value) -> Int {
        if case let .spans(s) = v { return s.string.utf16.count }
        guard case let .list(items) = v else { return 0 }
        var total = 0
        for item in items.prefix(maxSpans) { total += text(item).utf16.count }
        return total
    }

    static func text(_ item: Value) -> String {
        switch item {
        case let .record(r): return r["text"]?.text ?? ""
        case .null: return ""
        default: return item.text
        }
    }

    private struct InlineMark: Equatable {
        var isBold = false
        var link: Int?
    }

    public static func parse(_ spans: Value, markdown: String, boldInk: ColorRef?, linkWeight: String = "") -> LoomRichText {
        let parsed = LoomSpans.parse(spans)
        guard !markdown.isEmpty else { return parsed }
        let rich = markdown == LoomRichMarkdown.mode
        let bold = markdown != LoomMarkdown.linksOnly
        guard LoomMarkdown.mayHoldMarkers(parsed.string, rich: rich, bold: bold) else { return parsed }
        let singleFull = parsed.runs.count == 1 && parsed.runs[0].location == 0 && parsed.runs[0].length == parsed.string.utf16.count
        let ns: NSString? = singleFull ? nil : (parsed.string as NSString)
        guard parsed.runs.contains(where: { r in
            let t = singleFull ? parsed.string : ns!.substring(with: r.range)
            guard rich else { return LoomMarkdown.needsParsing(t, bold: bold) }
            return LoomRichMarkdown.hasMarker(t)
        }) else { return parsed }
        var string = ""
        var runs: [LoomRun] = []
        var location = 0
        func append(_ text: String, _ base: LoomRun, _ inner: LoomRun?) {
            let n = text.utf16.count
            guard n > 0 else { return }
            var run = base
            run.location = location
            run.length = n
            if let inner = inner {
                if let w = inner.weight { run.weight = w }
                if inner.italic { run.italic = true }
                if inner.strike { run.strike = true }
                if inner.spoiler { run.spoiler = true }
                if inner.code { run.code = true; run.mono = true; run.background = run.background ?? inner.background }
                if let l = inner.link { run.link = l }
                if inner.weight != nil, run.link == nil, let ink = boldInk { run.color = ink }
            }
            string += text
            location += n
            runs.append(run)
        }
        for base in parsed.runs {
            let t = singleFull ? parsed.string : ns!.substring(with: base.range)
            if rich {
                if !LoomRichMarkdown.hasMarker(t) {
                    append(t, base, nil)
                } else {
                    let md = LoomRichMarkdown.parse(t)
                    if md.runs.count == 1, md.runs[0].location == 0, md.runs[0].length == md.string.utf16.count {
                        append(md.string, base, md.runs[0])
                    } else {
                        let inner = md.string as NSString
                        for r in md.runs where NSMaxRange(r.range) <= inner.length { append(inner.substring(with: r.range), base, r) }
                    }
                }
            } else if LoomMarkdown.needsParsing(t, bold: bold) {
                let md = LoomMarkdown.parse(t, bold: bold)
                let count = md.string.utf16.count
                var marks = [InlineMark](repeating: InlineMark(), count: count)
                for r in md.bold { for i in r.location..<min(NSMaxRange(r), count) { marks[i].isBold = true } }
                for (index, l) in md.links.enumerated() { for i in l.range.location..<min(NSMaxRange(l.range), count) { marks[i] = InlineMark(isBold: linkWeight.isEmpty && marks[i].isBold, link: index) } }
                var i = 0
                var start = md.string.startIndex
                while i < count {
                    var j = i + 1
                    while j < count, marks[j] == marks[i] { j += 1 }
                    var mark = LoomRun(location: 0, length: 0)
                    if marks[i].isBold { mark.weight = markdown }
                    if let link = marks[i].link { mark.link = md.links[link].target; if !linkWeight.isEmpty { mark.weight = linkWeight } }
                    let end = md.string.utf16.index(start, offsetBy: j - i)
                    append(String(md.string[start..<end]), base, mark)
                    i = j
                    start = end
                }
            } else {
                append(t, base, nil)
            }
        }
        return LoomRichText(string: string, runs: runs)
    }

    public static func parse(_ v: Value) -> LoomRichText {
        if case let .spans(s) = v { return s.rich }
        guard case let .list(items) = v else { return LoomRichText(string: "", runs: []) }
        let limit = Swift.min(items.count, maxSpans)
        guard limit > 0 else { return LoomRichText(string: "", runs: []) }
        var string = ""
        if limit > 1 {
            var totalBytes = 0
            for idx in 0..<limit {
                if case let .record(r) = items[idx], let v = r["text"] {
                    totalBytes += v.text.utf8.count
                }
            }
            if totalBytes > 0 { string.reserveCapacity(totalBytes) }
        }
        var runs: [LoomRun] = []
        runs.reserveCapacity(limit)
        var location = 0
        for idx in 0..<limit {
            let item = items[idx]
            if case let .record(r) = item {
                let keys = r.shape.keys
                let values = r.values
                var t = ""
                var run = LoomRun(location: location, length: 0)
                var k = 0
                let count = values.count
                while k < count {
                    let key = keys[k]
                    let val = values[k]
                    k += 1
                    switch key.utf8.count {
                    case 4:
                        switch key {
                        case "text": t = val.text
                        case "link": if !val.isNull { let l = val.text; if !l.isEmpty { run.link = l } }
                        case "mono": run.mono = val.isTruthy
                        case "name": if !val.isNull { let n = val.text; if !n.isEmpty && n.utf8.count <= 128 { run.fontName = n } }
                        case "code": run.code = val.isTruthy
                        case "kern": if let v = val.asDouble, v.isFinite, v != 0 { run.kern = Swift.max(-100, Swift.min(100, v)) }
                        case "size": if let s = val.asDouble, s.isFinite { run.size = Swift.max(1, Swift.min(200, s)) }
                        case "pill": run.pill = val.isTruthy
                        default: break
                        }
                    case 5:
                        switch key {
                        case "color": run.color = ColorRef.operand(val)
                        case "badge": run.badge = val.isTruthy
                        case "block": run.block = val.isTruthy
                        case "emoji": if !val.isNull { let e = val.text; if !e.isEmpty { run.emoji = e } }
                        case "image": if !val.isNull { let i = val.text; if !i.isEmpty { run.image = i } }
                        case "style": if !val.isNull { let st = val.text; if !st.isEmpty, st.utf8.count <= 64 { run.style = st } }
                        case "quote": run.quote = LoomQuote.parse(val)
                        default: break
                        }
                    case 6:
                        switch key {
                        case "weight": if !val.isNull { run.weight = val.text }
                        case "italic": run.italic = val.isTruthy
                        case "strike": run.strike = val.isTruthy
                        default: break
                        }
                    case 7:
                        switch key {
                        case "rounded": run.rounded = val.isTruthy
                        case "spoiler": run.spoiler = val.isTruthy
                        default: break
                        }
                    case 9:
                        if key == "underline" { run.underline = val.isTruthy }
                    case 10:
                        if key == "background" { run.background = ColorRef(val) }
                    case 17:
                        if key == "backgroundPadding", let v = val.asDouble, v.isFinite { run.backgroundPadding = Swift.max(0, Swift.min(16, v)) }
                    default: break
                    }
                }
                let n = t.utf16.count
                guard n > 0 else { continue }
                run.length = n
                if location == 0 { string = t } else { string += t }
                location += n
                runs.append(run)
            } else {
                let t = item == .null ? "" : item.text
                let n = t.utf16.count
                guard n > 0 else { continue }
                if location == 0 { string = t } else { string += t }
                runs.append(LoomRun(location: location, length: n))
                location += n
            }
        }
        return LoomRichText(string: string, runs: runs)
    }

    private static func paintOnlySpan(_ span: LoomRecord) -> (text: String, color: String?)? {
        let keys = span.shape.keys
        let values = span.values
        let count = keys.count
        if count == 1 {
            guard keys[0] == "text", case let .string(s) = values[0] else { return nil }
            return (s, nil)
        }
        var text: String? = nil
        var color: String? = nil
        var hasBackground = false
        var hasZeroPadding = false
        var i = 0
        while i < count {
            let value = values[i]
            switch keys[i] {
            case "text":
                guard case let .string(s) = value else { return nil }
                text = s
            case "color":
                switch value {
                case .null: break
                case let .string(s): color = s.isEmpty ? nil : s
                default: return nil
                }
            case "background":
                switch value {
                case .null: break
                case let .string(s): if !s.isEmpty { hasBackground = true }
                default: return nil
                }
            case "backgroundPadding":
                switch value {
                case .null: break
                case .int(0), .double(0): hasZeroPadding = true
                default: return nil
                }
            default:
                return nil
            }
            i += 1
        }
        guard let text, !hasBackground || hasZeroPadding else { return nil }
        return (text, color)
    }

    private static func isPlainColorTransition(_ a: String?, _ b: String?) -> Bool {
        switch (a, b) {
        case (nil, nil): return false
        case let (x?, y?): return !LoomText.identical(x, y)
        default: return true
        }
    }

    @inline(__always)
    private static func classifyUTF8Byte(_ b0: UInt8, _ b1: UInt8) -> (width: Int, utf16: Int, plain: Bool) {
        if b0 < 0x80 {
            return b0 >= 0x20 && b0 <= 0x7E ? (1, 1, true) : (0, 0, false)
        }
        if b0 == 0xC2 {
            return (b1 >= 0xA0 && b1 <= 0xBF && b1 != 0xAD) ? (2, 1, true) : (0, 0, false)
        }
        if b0 == 0xC3 {
            return (b1 >= 0x80 && b1 <= 0xBF) ? (2, 1, true) : (0, 0, false)
        }
        if b0 == 0xD0 {
            return (b1 >= 0x90 && b1 <= 0xBF) ? (2, 1, true) : (0, 0, false)
        }
        if b0 == 0xD1 {
            return (b1 >= 0x80 && b1 <= 0x8F) ? (2, 1, true) : (0, 0, false)
        }
        if b0 >= 0xE3 && b0 <= 0xEE {
            return (3, 1, false)
        }
        if b0 == 0xF0 && b1 == 0x9F {
            return (4, 2, false)
        }
        return (0, 0, false)
    }

    private static func validatePiece(_ s: String, utf16: inout Int, needsFirstPlain: Bool, lastPlain: inout Bool) -> Bool {
        if #available(macOS 26, *) {
            let bytes = s.utf8.span
            let n = bytes.count
            var i = 0
            var first = true
            while i < n {
                let b0 = bytes[i]
                if b0 < 0x80 {
                    guard b0 >= 0x20 && b0 <= 0x7E else { return false }
                    utf16 += 1
                    guard utf16 <= 1_024 else { return false }
                    lastPlain = true
                    first = false
                    i += 1
                    continue
                }
                guard i + 1 < n else { return false }
                let cls = classifyUTF8Byte(b0, bytes[i + 1])
                guard cls.width > 0, i + cls.width <= n else { return false }
                if first && needsFirstPlain && !cls.plain { return false }
                utf16 += cls.utf16
                guard utf16 <= 1_024 else { return false }
                lastPlain = cls.plain
                first = false
                i += cls.width
            }
            return true
        }
        let view = s.utf8
        var idx = view.startIndex
        let end = view.endIndex
        var first = true
        while idx < end {
            let b0 = view[idx]
            if b0 < 0x80 {
                guard b0 >= 0x20 && b0 <= 0x7E else { return false }
                utf16 += 1
                guard utf16 <= 1_024 else { return false }
                lastPlain = true
                first = false
                view.formIndex(after: &idx)
                continue
            }
            let nextIdx = view.index(after: idx)
            guard nextIdx < end else { return false }
            let cls = classifyUTF8Byte(b0, view[nextIdx])
            guard cls.width > 0 else { return false }
            if first && needsFirstPlain && !cls.plain { return false }
            utf16 += cls.utf16
            guard utf16 <= 1_024 else { return false }
            lastPlain = cls.plain
            first = false
            var step = 0
            while step < cls.width {
                guard idx < end else { return false }
                view.formIndex(after: &idx)
                step += 1
            }
        }
        return true
    }

    private static func sliceEquals(_ whole: String, at offset: Int, _ part: String) -> Bool {
        if #available(macOS 26, *) {
            let a = whole.utf8.span
            let b = part.utf8.span
            let n = b.count
            guard offset + n <= a.count else { return false }
            var i = 0
            while i < n {
                if a[offset + i] != b[i] { return false }
                i += 1
            }
            return true
        }
        let av = whole.utf8
        let bv = part.utf8
        guard offset + bv.count <= av.count else { return false }
        var ai = av.index(av.startIndex, offsetBy: offset)
        var bi = bv.startIndex
        while bi < bv.endIndex {
            if av[ai] != bv[bi] { return false }
            av.formIndex(after: &ai)
            bv.formIndex(after: &bi)
        }
        return true
    }

    private static func partsMatchUTF8(_ oldParts: [(text: String, color: String?)], _ newParts: [(text: String, color: String?)], totalBytes: Int) -> Bool {
        if oldParts.count == 1 {
            let whole = oldParts[0].text
            var off = 0
            for p in newParts {
                guard sliceEquals(whole, at: off, p.text) else { return false }
                off += p.text.utf8.count
            }
            return true
        }
        if newParts.count == 1 {
            let whole = newParts[0].text
            var off = 0
            for p in oldParts {
                guard sliceEquals(whole, at: off, p.text) else { return false }
                off += p.text.utf8.count
            }
            return true
        }
        if #available(macOS 26, *) {
            var oi = 0, ni = 0, oo = 0, no = 0
            var remaining = totalBytes
            while remaining > 0 {
                let a = oldParts[oi].text.utf8.span
                let b = newParts[ni].text.utf8.span
                let step = min(a.count - oo, b.count - no)
                var k = 0
                while k < step {
                    if a[oo + k] != b[no + k] { return false }
                    k += 1
                }
                oo += step
                no += step
                remaining -= step
                if oo == a.count { oi += 1; oo = 0 }
                if no == b.count { ni += 1; no = 0 }
            }
            return true
        }
        var oi = 0, ni = 0
        var ov = oldParts[0].text.utf8, nv = newParts[0].text.utf8
        var oIdx = ov.startIndex, nIdx = nv.startIndex
        var remaining = totalBytes
        while remaining > 0 {
            if oIdx == ov.endIndex { oi += 1; ov = oldParts[oi].text.utf8; oIdx = ov.startIndex }
            if nIdx == nv.endIndex { ni += 1; nv = newParts[ni].text.utf8; nIdx = nv.startIndex }
            if ov[oIdx] != nv[nIdx] { return false }
            ov.formIndex(after: &oIdx)
            nv.formIndex(after: &nIdx)
            remaining -= 1
        }
        return true
    }

    private static func validateBorders(_ parts: [(text: String, color: String?)]) -> Bool {
        var utf16 = 0
        var lastPlain = false
        for i in 0..<parts.count {
            let border = i > 0 && isPlainColorTransition(parts[i - 1].color, parts[i].color)
            if border && !lastPlain { return false }
            guard validatePiece(parts[i].text, utf16: &utf16, needsFirstPlain: border, lastPlain: &lastPlain) else { return false }
        }
        return true
    }

    public static func isPaintOnlyHighlightChange(from old: Value, to new: Value) -> Bool {
        guard case let .list(oldItems) = old, case let .list(newItems) = new,
              !oldItems.isEmpty, !newItems.isEmpty else { return false }
        var oldParts: [(text: String, color: String?)] = []
        oldParts.reserveCapacity(oldItems.count)
        var oldBytes = 0
        for item in oldItems {
            guard case let .record(span) = item, let part = paintOnlySpan(span) else { return false }
            let n = part.text.utf8.count
            if n > 0 {
                oldBytes += n
                guard oldBytes <= 4_096 else { return false }
                oldParts.append(part)
            }
        }
        var newParts: [(text: String, color: String?)] = []
        newParts.reserveCapacity(newItems.count)
        var newBytes = 0
        for item in newItems {
            guard case let .record(span) = item, let part = paintOnlySpan(span) else { return false }
            let n = part.text.utf8.count
            if n > 0 {
                newBytes += n
                guard newBytes <= oldBytes else { return false }
                newParts.append(part)
            }
        }
        guard oldBytes == newBytes else { return false }
        if oldBytes == 0 { return true }
        guard partsMatchUTF8(oldParts, newParts, totalBytes: oldBytes) else { return false }
        if oldParts.count > 1 {
            guard validateBorders(oldParts) else { return false }
        }
        if newParts.count > 1 {
            guard validateBorders(newParts) else { return false }
        } else if oldParts.count == 1 {
            var utf16 = 0
            var lastPlain = false
            guard validatePiece(newParts[0].text, utf16: &utf16, needsFirstPlain: false, lastPlain: &lastPlain) else { return false }
        }
        return true
    }
}

public enum LoomRichMarkdown {
    public static let mode = "rich"

    public static let codeFill = ColorRef.alpha(.token("secondary"), 0.12)

    public static func parse(_ text: String) -> LoomRichText {
        parse(text, inLinkLabel: false)
    }

    static func hasMarker(_ text: String) -> Bool {
        func isMarker(_ byte: UInt8) -> Bool {
            switch byte {
            case 42, 126, 96, 91, 92, 124: return true
            default: return false
            }
        }
        if #available(macOS 26, *) {
            let bytes = text.utf8.span
            for index in bytes.indices where isMarker(bytes[index]) { return true }
            return false
        }
        return text.utf8.contains(where: isMarker)
    }

    private static func parse(_ text: String, inLinkLabel: Bool) -> LoomRichText {
        let star = UInt16(42), tilde = UInt16(126), tick = UInt16(96), open = UInt16(91), backslash = UInt16(92), pipe = UInt16(124)
        if !hasMarker(text) {
            let runs = text.isEmpty ? [] : [LoomRun(location: 0, length: text.utf16.count)]
            return LoomRichText(string: text, runs: runs)
        }
        let s = Array(text.utf16)
        var out: [UInt16] = []
        out.reserveCapacity(s.count)
        var runs: [LoomRun] = []
        var searchBudget = min(s.count, 1 << 20) * 8
        var bold = 0, italic = 0
        var strike = false, spoiler = false
        let code = s.contains(tick) ? LoomMarkdownCode.spans(in: s) : []
        let links = s.contains(open) ? LoomMarkdown.links(in: s, code: code) : []
        func first<Item>(_ items: [Item], from i: Int, _ open: (Item) -> Int) -> Item? {
            var lo = 0, hi = items.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if open(items[mid]) < i { lo = mid + 1 } else { hi = mid }
            }
            return lo < items.count && open(items[lo]) == i ? items[lo] : nil
        }
        func codeAt(_ i: Int) -> LoomMarkdownCode? { first(code, from: i) { $0.open } }
        func linkAt(_ i: Int) -> LoomMarkdownLink? { first(links, from: i) { $0.open } }

        func style() -> LoomRun {
            var r = LoomRun(location: out.count, length: 0)
            if bold > 0 { r.weight = "bold" }
            r.strike = strike
            r.italic = italic > 0
            r.spoiler = spoiler
            return r
        }
        func emit(_ chars: ArraySlice<UInt16>, _ r: LoomRun) {
            guard !chars.isEmpty else { return }
            var run = r
            run.location = out.count
            run.length = chars.count
            out.append(contentsOf: chars)
            if var last = runs.last, last.sameStyle(run), last.location + last.length == run.location {
                last.length += run.length
                runs[runs.count - 1] = last
            } else {
                runs.append(run)
            }
        }
        func isKeycap(at i: Int) -> Bool {
            guard s[i] == star, i + 1 < s.count else { return false }
            let enclosing = s[i + 1] == 0xFE0F ? i + 2 : i + 1
            return enclosing < s.count && s[enclosing] == 0x20E3
        }
        func isSpace(at i: Int) -> Bool {
            if i < 0 || i >= s.count { return true }
            let u = s[i]
            if u < 0x80 { return u == 32 || (u >= 9 && u <= 13) }
            return Unicode.Scalar(u)?.properties.isWhitespace == true
        }
        func isWord(at i: Int) -> Bool {
            guard s.indices.contains(i), let scalar = Unicode.Scalar(s[i]) else { return false }
            return scalar.properties.isAlphabetic || scalar.properties.numericType != nil
        }
        func isEscapable(_ unit: UInt16) -> Bool {
            if inLinkLabel { return LoomMarkdown.isASCIIPunctuation(unit) }
            switch unit {
            case star, tilde, tick, open, 93, backslash, 95, pipe: return true
            default: return false
            }
        }
        func skipped(at i: Int) -> Int? {
            switch s[i] {
            case backslash: return i + 2
            case tick: return codeAt(i)?.end
            case open: return linkAt(i).map { $0.end + 1 }
            default: return nil
            }
        }
        func runEnd(at i: Int) -> Int {
            var end = i + 1
            while end < s.count, s[end] == s[i] { end += 1 }
            return end
        }
        func closes(_ mark: UInt16, longest: Int, from: Int) -> Bool {
            var j = from
            while searchBudget > 0, j < s.count - 1 {
                searchBudget -= 1
                if let next = skipped(at: j) { j = next; continue }
                guard s[j] == mark else { j += 1; continue }
                let end = runEnd(at: j)
                if (2...longest).contains(end - j) { return true }
                j = end
            }
            return false
        }
        func starMarks() -> [Int8] {
            var found: [LoomMarkdownStars] = []
            var j = 0
            while j < s.count {
                if let next = skipped(at: j) { j = next; continue }
                guard s[j] == star, !isKeycap(at: j) else { j += 1; continue }
                let start = j
                while j < s.count, s[j] == star, !isKeycap(at: j) { j += 1 }
                let opens = !isSpace(at: j) && !([41, 93, 125].contains(s[j]) && isWord(at: start - 1))
                let closes = !isSpace(at: start - 1) && !([40, 91, 123].contains(s[start - 1]) && isWord(at: j))
                found.append(LoomMarkdownStars(start: start, length: j - start, opens: opens, closes: closes))
            }
            return LoomMarkdownStars.marks(found, count: s.count)
        }
        let marks = s.contains(star) ? starMarks() : []

        var i = 0
        while i < s.count {
            let c = s[i]
            if c == backslash, i + 1 < s.count, isEscapable(s[i + 1]) {
                emit(s[(i + 1)...(i + 1)], style())
                i += 2
                continue
            }
            if c == tick, let span = codeAt(i) {
                var r = style()
                r.mono = true
                r.code = true
                r.background = codeFill
                emit(s[span.content], r)
                i = span.end
                continue
            }
            if c == star {
                let mark = Int(marks[i])
                switch abs(mark) {
                case 2: bold += mark.signum()
                case 1: italic += mark
                default: emit(s[i...i], style())
                }
                i += max(1, abs(mark))
                continue
            }
            if c == pipe || c == tilde, i + 1 < s.count, s[i + 1] == c {
                let end = runEnd(at: i), longest = c == pipe ? 3 : 2
                if end - i > longest {
                    emit(s[i..<end], style())
                    i = end
                    continue
                }
                if (c == pipe ? spoiler : strike) || closes(c, longest: longest, from: i + 2) {
                    if c == pipe { spoiler.toggle() } else { strike.toggle() }
                } else {
                    emit(s[i..<(i + 2)], style())
                }
                i += 2
                continue
            }
            if c == open, let link = linkAt(i) {
                let target = LoomMarkdown.unescape(String(utf16Units: s[link.target]))
                let label = parse(String(utf16Units: s[(i + 1)..<link.close]), inLinkLabel: true)
                let units = Array(label.string.utf16)
                for inner in label.runs {
                    var r = inner
                    if bold > 0 { r.weight = "bold" }
                    r.strike = r.strike || strike
                    r.italic = r.italic || italic > 0
                    r.spoiler = r.spoiler || spoiler
                    r.link = target
                    emit(units[inner.location..<(inner.location + inner.length)], r)
                }
                i = link.end + 1
                continue
            }
            var j = i + 1
            while j < s.count {
                let u = s[j]
                if u == star || u == tilde || u == tick || u == open || u == backslash || (u == pipe && j + 1 < s.count && s[j + 1] == pipe) { break }
                j += 1
            }
            emit(s[i..<j], style())
            i = j
        }
        return LoomRichText(string: String(utf16Units: out[...]), runs: runs)
    }
}
