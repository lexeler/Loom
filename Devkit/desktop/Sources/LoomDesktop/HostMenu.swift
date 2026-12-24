import CLoomHost
import Foundation
import LoomCore

final class HostMenu {
    struct Slider: Equatable {
        let min: Double
        let max: Double
        let value: Double
        let mid: Double?
        let icon: String
        let iconOff: String
        let onChange: String?

        var isSpeed: Bool { icon == "menu_speed" }
        var middle: Double { mid ?? (min + (max - min) / 2) }

        static func parse(_ value: Value) -> Slider? {
            guard case let .record(fields) = value else { return nil }
            let low = fields["min"]?.asFiniteDouble ?? 0, high = fields["max"]?.asFiniteDouble ?? 1
            guard high > low else { return nil }
            let current = Swift.min(high, Swift.max(low, fields["value"]?.asFiniteDouble ?? low))
            let mid = fields["mid"]?.asFiniteDouble.map { Swift.min(high, Swift.max(low, $0)) }
            let icon = fields["icon"]?.text ?? ""
            let off = fields["iconOff"]?.text ?? fields["mutedIcon"]?.text ?? ""
            let onChange = fields["onChange"]?.asString.flatMap { $0.isEmpty ? nil : $0 }
            return Slider(min: low, max: high, value: current, mid: mid, icon: icon, iconOff: off.isEmpty ? icon : off, onChange: onChange)
        }

        func snapped(_ raw: Double) -> Double {
            var v = Swift.min(max, Swift.max(min, raw))
            let m = middle
            if abs(v - m) < 0.08 { v = m }
            if v <= min + 0.08 { v = min }
            if v >= max - 0.08 { v = max }
            return Swift.min(max, Swift.max(min, v))
        }

        func fraction(_ v: Double) -> Double {
            (Swift.min(max, Swift.max(min, v)) - min) / (max - min)
        }

        func spoken(_ v: Double) -> String { isSpeed ? Self.formatTenths(v, suffix: "x") : Value.double((v * 100).rounded()).text + "%" }

        static func formatTenths(_ v: Double, suffix: String) -> String {
            let tenths = Int(Swift.max(-1e9, Swift.min(1e9, v * 10)).rounded()), sign = tenths < 0 ? "-" : "", mag = abs(tenths)
            return "\(sign)\(mag / 10).\(mag % 10)\(suffix)"
        }
    }

    struct Tile: Equatable {
        enum Kind: Equatable { case media, image, icon }

        let id: Value
        let label: String
        let source: String
        let kind: Kind
        let size: Double

        var cell: Double { size + 8 }
    }

    struct Accessory: Equatable {
        enum Kind: Equatable {
            case text(String, ColorRef?)
            case spinner(ColorRef?, CGSize)
        }

        let kind: Kind
        let gap: Double

        static func parse(_ value: Value) -> Accessory? {
            guard case let .record(fields) = value else { return nil }
            let gap = Swift.max(0, fields["gap"]?.asFiniteDouble ?? 0)
            if let text = fields["text"]?.text, !text.isEmpty {
                return Accessory(kind: .text(text, fields["color"].flatMap(ColorRef.init)), gap: gap)
            }
            if fields["spinner"]?.isTruthy == true {
                let w = fields["width"]?.asFiniteDouble.flatMap { $0 > 0 ? $0 : nil } ?? 16
                let h = fields["height"]?.asFiniteDouble.flatMap { $0 > 0 ? $0 : nil } ?? w
                return Accessory(kind: .spinner(fields["color"].flatMap(ColorRef.init), CGSize(width: w, height: h)), gap: gap)
            }
            return nil
        }
    }

    struct Placement: Equatable {
        let trailingAnchor: String
        let anchorX: Double
        let anchorY: Double

        static func parse(_ fields: [String: Value]) -> Placement? {
            guard let id = fields["trailingAnchor"]?.asString, !id.isEmpty else { return nil }
            return Placement(trailingAnchor: id, anchorX: fields["anchorX"]?.asFiniteDouble ?? 0, anchorY: fields["anchorY"]?.asFiniteDouble ?? 0)
        }
    }

    struct Item {
        let entry: LoomMenuEntry
        let id: Value
        let detail: String
        let hasSubtitle: Bool
        let spans: Value?
        let checked: Bool
        let destructive: Bool
        let picks: Bool
        let full: Bool
        let wrap: Double
        let accessory: Accessory?
        let slider: Slider?
        let follow: String?
        let sliderPreset: Double?
        let strip: [Tile]
        let children: [Item]

        static func read(_ values: [Value]) -> [Item] {
            var items: [Item] = []
            for (index, value) in values.enumerated() {
                let fields = (value.fields ?? ["title": value]).filter { $0.value != .null }
                if fields["media"] != nil {
                    Log.note("menu row with media is not drawn")
                    continue
                }
                func flag(_ name: String, _ missing: Bool = false) -> Bool { fields[name]?.isTruthy ?? missing }
                let children = read(fields["items"]?.asList ?? [])
                if flag("omitEmpty") && children.isEmpty { continue }
                let slider = fields["slider"].flatMap(Slider.parse)
                let strip = readStrip(fields["strip"])
                if fields["strip"] != nil && strip.isEmpty { continue }
                if fields["slider"] != nil && slider == nil { continue }
                let spansValue: Value? = fields["spans"].flatMap { value in
                    switch value {
                    case let .list(items) where !items.isEmpty: return value
                    case let .spans(parsed) where !parsed.isEmpty: return value
                    default: return nil
                    }
                }
                let plainSpans = spansValue.map(LoomSpans.plainText) ?? ""
                let title = fields["title"]?.text ?? plainSpans
                let rawDetail = fields["detail"]?.text ?? ""
                let rawSubtitle = fields["subtitle"]?.text ?? ""
                let detail = rawDetail.isEmpty ? rawSubtitle : rawDetail
                let hasSubtitle = rawDetail.isEmpty && !rawSubtitle.isEmpty
                let follow = fields["follow"]?.asString.flatMap { $0.isEmpty ? nil : $0 }
                let header = flag("header")
                let inert = header || follow != nil || slider != nil || !strip.isEmpty
                var entry = LoomMenuEntry(title: title, enabled: flag("enabled", true) && !header, separator: flag("separator"),
                                          key: fields["key"]?.text ?? "", submenu: children.map(\.entry), data: .int(items.count),
                                          hovers: flag("hover") && !inert && children.isEmpty)
                entry.inert = inert
                entry.picksWithSubmenu = !children.isEmpty && fields["id"] != nil && flag("picks", true)
                items.append(Item(entry: entry, id: fields["id"] ?? .int(index), detail: detail, hasSubtitle: hasSubtitle, spans: spansValue,
                                  checked: flag("checked"), destructive: flag("destructive"), picks: flag("picks", true), full: flag("full"),
                                  wrap: max(0, fields["wrap"]?.asFiniteDouble ?? 0), accessory: fields["accessory"].flatMap(Accessory.parse),
                                  slider: slider, follow: follow, sliderPreset: fields["sliderPreset"]?.asFiniteDouble, strip: strip, children: children))
            }
            return LoomMenuEntry.purify(items.map(\.entry)).compactMap { $0.data.asInt.map { items[$0] } }
        }

        private static func readStrip(_ value: Value?) -> [Tile] {
            guard let list = value?.asList else { return [] }
            return list.compactMap { entry in
                guard case let .record(fields) = entry else { return nil }
                let id = fields["id"] ?? .null
                let kind: Tile.Kind, source: String
                if let media = fields["media"]?.text, !media.isEmpty {
                    (kind, source) = (.media, media)
                } else if let image = fields["image"]?.text, !image.isEmpty {
                    (kind, source) = (.image, image)
                } else if let icon = fields["icon"]?.text, !icon.isEmpty {
                    (kind, source) = (.icon, icon)
                } else {
                    (kind, source) = (.media, "")
                }
                guard id != .null || !source.isEmpty else { return nil }
                let size = fields["size"]?.asFiniteDouble.flatMap { $0 > 0 ? $0 : nil } ?? 26
                return Tile(id: id, label: fields["label"]?.text ?? "", source: source, kind: kind, size: size)
            }
        }
    }

    struct Row {
        let item: Item
        let y: Double
        let height: Double
        let title: TextBlock?
        let richTitle: Typesetter.Placed?
        let detail: TextBlock?
        let key: TextBlock?
        let accessoryText: TextBlock?
    }

    final class Panel: Sendable {}

    struct Level {
        let panel = Panel()
        let rows: [Row]
        let entries: [LoomMenuEntry]
        let height: Double
        let parentRow: Int?
        var frame: CGRect
        var scroll = 0.0
        var selected: Int?
        var loadedMoreCount: Int?

        var overflow: Double { max(0, height - Double(frame.height)) }

        func frame(of row: Int) -> CGRect { CGRect(x: frame.minX, y: frame.minY + CGFloat(rows[row].y - scroll), width: frame.width, height: CGFloat(rows[row].height)) }

        func row(at p: CGPoint) -> Int? {
            pointerRows(at: p, includingHighlight: false).hovered
        }

        func pointerRows(at p: CGPoint, includingHighlight: Bool) -> (hovered: Int?, highlighted: Int?) {
            guard frame.contains(p) else { return (nil, nil) }
            return LoomMenuSubtree.pointerRows(rects: { frame(of: $0) }, entries: entries, at: p, includingHighlight: includingHighlight)
        }

        func sliderRow(at p: CGPoint) -> (row: Int, slider: Slider)? {
            guard frame.contains(p) else { return nil }
            for (index, row) in rows.enumerated() where row.item.entry.enabled {
                if let slider = row.item.slider, frame(of: index).contains(p) { return (index, slider) }
            }
            return nil
        }

        func sliderTrack(of row: Int, slider: Slider, rightToLeft: Bool) -> CGRect {
            let place = frame(of: row)
            let leading = slider.isSpeed ? HostMenu.inset + HostMenu.side + 18 + 10 : HostMenu.inset + 11 + 18 + 9
            let trailing = slider.isSpeed ? HostMenu.inset + HostMenu.side + 34 + 10 : HostMenu.inset + 2 + 9
            let width = max(1, Double(place.width) - leading - trailing)
            let x = rightToLeft ? Double(place.maxX) - leading - width : Double(place.minX) + leading
            return CGRect(x: x, y: Double(place.minY), width: width, height: Double(place.height))
        }

        func stripTileRects(of row: Int, rightToLeft: Bool) -> [CGRect] {
            let tiles = rows[row].item.strip
            guard !tiles.isEmpty else { return [] }
            let place = frame(of: row)
            var cursor = 6.0
            return tiles.map { tile in
                let side = tile.cell
                let x = rightToLeft ? Double(place.maxX) - cursor - side : Double(place.minX) + cursor
                let y = Double(place.midY) - side / 2
                cursor += side + 2
                return CGRect(x: x, y: y, width: side, height: side)
            }
        }

        func stripTile(at p: CGPoint, rightToLeft: Bool) -> (row: Int, tile: Int)? {
            guard frame.contains(p) else { return nil }
            for (index, row) in rows.enumerated() where !row.item.strip.isEmpty {
                guard frame(of: index).contains(p) else { continue }
                for (tileIndex, rect) in stripTileRects(of: index, rightToLeft: rightToLeft).enumerated() where rect.contains(p) {
                    return (index, tileIndex)
                }
            }
            return nil
        }

        mutating func reveal(_ row: Int) {
            let shown = rows[row], page = Double(frame.height)
            scroll = max(0, min(overflow, shown.y < scroll + HostMenu.inset ? shown.y - HostMenu.inset : max(scroll, shown.y + shown.height + HostMenu.inset - page)))
        }
    }

    static let inset = 5.0
    static let side = 9.0
    static let row = 28.0
    static let line = 9.0
    static let margin = 4.0
    static let corner = 12.0
    static let minWidth = 110.0
    static let maxHeight = 600.0
    static let hoverDelay = 0.5
    static let loadMoreThreshold = 200.0

    private(set) var levels: [Level] = []
    private(set) weak var opener: Screen?
    private let size: CGSize
    private let type: Typesetter
    private let clock: Clock
    let rightToLeft: Bool
    private let origin: CGPoint
    private var pointer: CGPoint?
    private var pressedInside = false
    private var opening: (() -> Void)?
    private var closing: (panel: Panel, cancel: () -> Void)?
    private var hoverArmed: (level: Int, row: Int)?
    private var hoverTimer: (() -> Void)?
    private(set) var hoveredStrip: (level: Int, row: Int, tile: Int)?
    private(set) var hoveredSlider: (level: Int, row: Int)?
    private var activeSlider: (level: Int, row: Int, id: Value, slider: Slider, value: Double)?
    private var sliderValues: [Value: Double] = [:]
    private(set) var latestSlide: Double?
    private var keyboard = LoomMenuKeyboard(submenus: true)
    private var done: ((Value?) -> Void)?
    private let onHover: ((Value) -> Void)?
    private let onSlide: ((Item, Slider, Double, Bool) -> Void)?
    private let onMore: ((Value) -> Void)?

    init?(_ items: [Item], from opener: Screen, at p: CGPoint, anchor: CGRect? = nil, placement: Placement? = nil, covering covered: CGRect? = nil, in size: CGSize, type: Typesetter, clock: Clock,
          hover: ((Value) -> Void)? = nil, slide: ((Item, Slider, Double, Bool) -> Void)? = nil, more: ((Value) -> Void)? = nil, done: @escaping (Value?) -> Void) {
        guard !items.isEmpty else { return nil }
        (self.opener, self.size, self.type, self.clock, rightToLeft, origin) = (opener, size, type, clock, opener.rightToLeft, p)
        (self.onHover, self.onSlide, self.onMore, self.done) = (hover, slide, more, done)
        var level = measure(items, parentRow: nil)
        if let covered { level.frame.size.width = max(level.frame.width, min(covered.width, size.width - CGFloat(Self.margin) * 2)) }
        let width = Double(level.frame.width), height = Double(level.frame.height)
        func fit(_ at: Double, _ length: Double, _ limit: Double) -> Double {
            max(Self.margin, at + length <= limit - Self.margin ? at : at - length >= Self.margin ? at - length : limit - length - Self.margin)
        }
        let x: Double, y: Double
        if let covered {
            let row = items.firstIndex(where: \.checked) ?? 0
            level.reveal(row)
            level.selected = level.entries[row].enabled ? row : nil
            x = max(Self.margin, min(Double(size.width) - width - Self.margin, Double(rightToLeft ? covered.maxX : covered.minX) - (rightToLeft ? width : 0)))
            y = max(Self.margin, min(Double(size.height) - height - Self.margin, Double(covered.midY - level.frame(of: row).midY + level.frame.minY)))
        } else if let anchor, let placement {
            let rawX = rightToLeft ? Double(anchor.maxX) - placement.anchorX : Double(anchor.minX) + placement.anchorX - width
            let rawY = Double(anchor.minY) + placement.anchorY
            x = max(Self.margin, min(Double(size.width) - width - Self.margin, rawX))
            y = max(Self.margin, min(Double(size.height) - height - Self.margin, rawY))
        } else {
            x = rightToLeft && Double(p.x) - width >= Self.margin ? Double(p.x) - width : fit(Double(p.x), width, Double(size.width))
            y = fit(Double(p.y), height, Double(size.height))
        }
        level.frame.origin = CGPoint(x: x, y: y)
        levels = [level]
    }

    func sliderValue(for item: Item, slider: Slider) -> Double {
        sliderValues[item.id] ?? slider.value
    }

    func isChecked(_ item: Item) -> Bool {
        if let preset = item.sliderPreset, let live = latestSlide {
            return (live * 10).rounded() == (preset * 10).rounded()
        }
        return item.checked
    }

    private func measure(_ items: [Item], parentRow: Int?) -> Level {
        let palette = type.palette, face = palette.face(.init()), limit = max(60, Double(size.width) - Self.margin * 2 - (Self.inset + Self.side) * 2)
        let mediumFace = palette.face(FontSpec(weight: "medium"))
        let accessoryFace = Face(family: Palette.system, size: 11, weight: Palette.weight("medium"))
        let followFace = Face(family: Palette.rounded, size: 13, weight: Palette.weight("semibold"), tabular: true)
        func block(_ text: String, _ ink: Ink, face: Face = face, width: Double = .infinity, lines: Int = 1) -> TextBlock {
            type.block(Typesetter.Key(spans: [Span(text: text, face: face, ink: ink)], width: min(limit, width), limit: lines))
        }
        var y = Self.inset, width = Self.minWidth, rows: [Row] = []
        for item in items {
            if item.entry.separator {
                rows.append(Row(item: item, y: y, height: Self.line, title: nil, richTitle: nil, detail: nil, key: nil, accessoryText: nil))
                y += Self.line
                continue
            }
            if !item.strip.isEmpty {
                let stripW = 12 + item.strip.reduce(0) { $0 + $1.cell } + Double(max(0, item.strip.count - 1)) * 2
                let stripH = item.strip.reduce(0) { max($0, $1.cell) } + 2
                width = max(width, stripW)
                rows.append(Row(item: item, y: y, height: stripH, title: nil, richTitle: nil, detail: nil, key: nil, accessoryText: nil))
                y += stripH
                continue
            }
            if let slider = item.slider {
                let minW = slider.isSpeed ? 212.0 : 218.0
                width = max(width, minW)
                rows.append(Row(item: item, y: y, height: Self.row, title: nil, richTitle: nil, detail: nil, key: nil, accessoryText: nil))
                y += Self.row
                continue
            }
            if item.follow != nil {
                let title = block(item.entry.title, palette.ink(.token("text"), "text"), face: followFace)
                width = max(width, Double(title.size.width).rounded(.up) + 48)
                rows.append(Row(item: item, y: y, height: 24, title: title, richTitle: nil, detail: nil, key: nil, accessoryText: nil))
                y += 24
                continue
            }
            let on = item.entry.enabled && !item.entry.inert, name = item.entry.title
            let ink = !on ? palette.ink(.token("secondary"), "secondary") : item.destructive ? palette.ink(.token("red"), "red") : palette.ink(.token("text"), "text")
            let title: TextBlock, richTitle: Typesetter.Placed?
            if let spans = item.spans {
                let spanWidth = item.wrap > 0 ? min(limit, item.wrap) : limit
                let spanLines = item.wrap > 0 ? 0 : name.contains("\n") ? 2 : 1
                let rich = type.richPlaced(spans, style: item.hasSubtitle ? FontSpec(weight: "medium") : .init(), ink: ink, width: spanWidth, lines: spanLines)
                (title, richTitle) = (rich.block, rich)
            } else if item.wrap > 0 {
                (title, richTitle) = (block(name, ink, face: item.hasSubtitle ? mediumFace : face, width: item.wrap, lines: 0), nil)
            } else {
                let shown = !item.full && name.count > 30 && !item.entry.inert ? String(name.prefix(27)) + "..." : name
                (title, richTitle) = (block(shown, ink, face: item.hasSubtitle ? mediumFace : face), nil)
            }
            let detail = item.detail.isEmpty ? nil : block(item.detail, palette.ink(.token("secondary"), "secondary"))
            let key = item.entry.key.isEmpty ? nil : block(Self.shortcut(item.entry.key), palette.ink(.token("secondary"), "secondary"))
            var accessoryText: TextBlock?
            let accessoryW: Double
            if let accessory = item.accessory {
                switch accessory.kind {
                case let .text(text, color):
                    let acc = block(text, palette.ink(color, "white"), face: accessoryFace)
                    accessoryText = acc
                    accessoryW = max(16.0, Double(acc.size.width).rounded(.up) + 8) + accessory.gap + 8
                case let .spinner(_, sz):
                    accessoryW = Double(sz.width) + accessory.gap + 8
                }
            } else {
                accessoryW = 0
            }
            let height = max(Self.row, Double(title.size.height + (detail?.size.height ?? 0)) + 10)
            let checkW = (item.checked || item.sliderPreset != nil) ? 23.0 : 0
            let trailing = accessoryW + (key.map { Double($0.size.width) + 20 } ?? 0) + (item.children.isEmpty ? 0 : 23) + checkW
            width = max(width, (Self.inset + Self.side) * 2 + Double(max(title.size.width, detail?.size.width ?? 0)).rounded(.up) + trailing)
            rows.append(Row(item: item, y: y, height: height, title: title, richTitle: richTitle, detail: detail, key: key, accessoryText: accessoryText))
            y += height
        }
        let height = y + Self.inset, page = max(Self.row, min(Self.maxHeight, Double(size.height) - Self.margin * 2))
        return Level(rows: rows, entries: items.map(\.entry), height: height, parentRow: parentRow,
                     frame: CGRect(x: 0, y: 0, width: min(width, Double(size.width) - Self.margin * 2), height: min(height, page)))
    }

    static func shortcut(_ key: String) -> String {
        #if os(macOS)
        return key
        #else
        let names: [Character: String] = ["⌘": "Ctrl+", "⌃": "Ctrl+", "⇧": "Shift+", "⌥": "Alt+", "↩": "Enter", "⌤": "Enter", "⌫": "Backspace", "⌦": "Delete"]
        return key.map { names[$0] ?? String($0) }.joined()
        #endif
    }

    private func present(from index: Int, row: Int) {
        let parent = levels[index]
        guard parent.rows.indices.contains(row), parent.entries[row].enabled, !parent.rows[row].item.children.isEmpty else { return }
        if index + 1 < levels.count {
            if levels[index + 1].parentRow == row { return }
            levels.removeSubrange((index + 1)...)
        }
        var level = measure(parent.rows[row].item.children, parentRow: row)
        let item = parent.frame(of: row), width = level.frame.width, overlap = CGFloat(Self.inset), margin = CGFloat(Self.margin)
        let after = item.maxX - overlap, before = item.minX + overlap - width
        let fitsAfter = after + width <= size.width - margin, fitsBefore = before >= margin
        let x = rightToLeft ? (fitsBefore || !fitsAfter ? before : after) : (fitsAfter || !fitsBefore ? after : before)
        level.frame.origin = CGPoint(x: max(margin, min(size.width - width - margin, x)),
                                     y: max(margin, min(size.height - level.frame.height - margin, item.minY - 8)))
        levels.append(level)
        levels[index].selected = row
    }

    private func level(at p: CGPoint) -> Int? { levels.lastIndex { $0.frame.contains(p) } }

    private func sliderValue(at p: CGPoint, level index: Int, row: Int, slider: Slider) -> Double {
        let track = levels[index].sliderTrack(of: row, slider: slider, rightToLeft: rightToLeft)
        let rawFrac = Double((p.x - track.minX) / track.width)
        let frac = min(1, max(0, rightToLeft ? 1 - rawFrac : rawFrac))
        return slider.snapped(slider.min + frac * (slider.max - slider.min))
    }

    private func armHover(level index: Int?, row: Int?) {
        if index == hoverArmed?.level && row == hoverArmed?.row { return }
        hoverTimer?()
        hoverTimer = nil
        hoverArmed = nil
        guard let onHover, let index, let row, levels.indices.contains(index), levels[index].entries.indices.contains(row) else { return }
        let entry = levels[index].entries[row]
        guard entry.hovers && entry.selectable && entry.enabled else { return }
        hoverArmed = (index, row)
        let id = levels[index].rows[row].item.id
        hoverTimer = clock.schedule(Self.hoverDelay) { [weak self] in
            guard let self, self.hoverArmed?.level == index, self.hoverArmed?.row == row,
                  self.levels.indices.contains(index), self.levels[index].rows.indices.contains(row),
                  self.levels[index].rows[row].item.id == id else { return }
            self.hoverTimer = nil
            onHover(id)
        }
    }

    func move(_ p: CGPoint) {
        if let active = activeSlider, levels.indices.contains(active.level), levels[active.level].rows.indices.contains(active.row) {
            pointer = p
            let v = sliderValue(at: p, level: active.level, row: active.row, slider: active.slider)
            if v != active.value {
                let item = levels[active.level].rows[active.row].item
                activeSlider = (active.level, active.row, active.id, active.slider, v)
                sliderValues[active.id] = v
                latestSlide = v
                onSlide?(item, active.slider, v, false)
            }
            return
        }
        guard pointer != p else { return }
        pointer = p
        opening?()
        opening = nil
        hoveredStrip = nil
        hoveredSlider = nil
        guard let index = level(at: p) else {
            levels[levels.count - 1].selected = nil
            armHover(level: nil, row: nil)
            return
        }
        if let hit = levels[index].stripTile(at: p, rightToLeft: rightToLeft) {
            hoveredStrip = (index, hit.row, hit.tile)
            levels[index].selected = nil
            armHover(level: nil, row: nil)
            if index + 1 < levels.count { close(levels[index + 1].panel) }
            return
        }
        if let hit = levels[index].sliderRow(at: p) {
            hoveredSlider = (index, hit.row)
            levels[index].selected = nil
            armHover(level: nil, row: nil)
            if index + 1 < levels.count { close(levels[index + 1].panel) }
            return
        }
        let child = levels.indices.contains(index + 1) ? levels[index + 1] : nil
        let rows = levels[index].pointerRows(at: p, includingHighlight: true)
        let move = LoomMenuSubtree.pointerMove(over: rows, entries: levels[index].entries, selected: levels[index].selected, childRow: child?.parentRow)
        levels[index].selected = move.highlighted ?? (child?.parentRow == rows.hovered ? rows.hovered : nil)
        armHover(level: index, row: move.highlighted)
        if move.leavesSubmenu, let child { close(child.panel) }
        guard let row = move.opening else { return }
        opening = clock.schedule(LoomMenuSubtree.openDelay) { [weak self] in
            guard let self, let pointer, self.level(at: pointer) == index, levels[index].row(at: pointer) == row else { return }
            present(from: index, row: row)
        }
    }

    func leave() {
        pointer = nil
        opening?()
        opening = nil
        armHover(level: nil, row: nil)
        hoveredStrip = nil
        hoveredSlider = nil
        if !levels.isEmpty { levels[levels.count - 1].selected = nil }
    }

    private func close(_ panel: Panel) {
        guard closing?.panel !== panel else { return }
        closing?.cancel()
        closing = (panel, clock.schedule(LoomMenuSubtree.closeDelay) { [weak self] in
            guard let self else { return }
            closing = nil
            guard let pointer, let index = levels.firstIndex(where: { $0.panel === panel }), index > 0,
                  (level(at: pointer) ?? 0) < index, levels[index - 1].row(at: pointer) != levels[index].parentRow else { return }
            levels.removeSubrange(index...)
        })
    }

    private func cancelTimers() {
        opening?()
        closing?.cancel()
        hoverTimer?()
        (opening, closing, hoverTimer, hoverArmed) = (nil, nil, nil, nil)
    }

    func press(_ p: CGPoint) -> Bool {
        guard let index = level(at: p) else {
            pressedInside = false
            finish(nil)
            return false
        }
        pressedInside = true
        if let hit = levels[index].sliderRow(at: p) {
            cancelTimers()
            let item = levels[index].rows[hit.row].item
            let v = sliderValue(at: p, level: index, row: hit.row, slider: hit.slider)
            activeSlider = (index, hit.row, item.id, hit.slider, v)
            sliderValues[item.id] = v
            latestSlide = v
            onSlide?(item, hit.slider, v, false)
            return true
        }
        return true
    }

    func release(_ p: CGPoint) {
        if let active = activeSlider {
            activeSlider = nil
            pressedInside = false
            if levels.indices.contains(active.level), levels[active.level].rows.indices.contains(active.row) {
                let item = levels[active.level].rows[active.row].item
                let v = sliderValue(at: p, level: active.level, row: active.row, slider: active.slider)
                sliderValues[active.id] = v
                latestSlide = v
                onSlide?(item, active.slider, v, true)
            }
            return
        }
        guard pressedInside || hypot(p.x - origin.x, p.y - origin.y) > 4 else { return }
        pressedInside = false
        guard let index = level(at: p) else { return }
        if let hit = levels[index].stripTile(at: p, rightToLeft: rightToLeft) {
            let tile = levels[index].rows[hit.row].item.strip[hit.tile]
            if tile.id != .null { finish(tile.id) }
            return
        }
        guard let row = levels[index].row(at: p) else { return }
        activate(index, row, byPointer: true)
    }

    private func activate(_ index: Int, _ row: Int, byPointer: Bool) {
        let item = levels[index].rows[row].item
        switch LoomMenuSubtree.activation(item.entry, byMouse: byPointer) {
        case .ignore: break
        case .pick: if item.picks { finish(item.id) }
        case let .submenu(focus):
            present(from: index, row: row)
            if focus == .keyboard, let opened = levels.last, opened.parentRow == row, case let .select(first) = action(LoomMenuKeyPress(key: "down"), on: opened) { select(first) }
        }
    }

    private func action(_ press: LoomMenuKeyPress, on level: Level) -> LoomMenuKeyboard.Action {
        keyboard.press(press, entries: level.entries, selected: level.selected, parentRow: level.parentRow, rtl: rightToLeft)
    }

    func scroll(_ p: CGPoint, dy: Double) {
        guard let index = level(at: p) else { return }
        armHover(level: nil, row: nil)
        levels[index].scroll = max(0, min(levels[index].overflow, levels[index].scroll - dy))
        levels[index].selected = levels[index].row(at: p).flatMap { levels[index].entries[$0].enabled ? $0 : nil }
        scrolled(index)
    }

    private func scrolled(_ index: Int) {
        if index + 1 < levels.count { levels.removeSubrange((index + 1)...) }
        if let onMore, levels[index].overflow > 0, levels[index].overflow - levels[index].scroll <= Self.loadMoreThreshold,
           levels[index].loadedMoreCount != levels[index].rows.count {
            levels[index].loadedMoreCount = levels[index].rows.count
            let target: Value
            if index == 0 {
                target = .null
            } else if let parentRow = levels[index].parentRow, levels[index - 1].rows.indices.contains(parentRow) {
                target = levels[index - 1].rows[parentRow].item.id
            } else {
                target = .null
            }
            onMore(target)
        }
    }

    private func select(_ row: Int?) {
        levels[levels.count - 1].selected = row
        if let row { levels[levels.count - 1].reveal(row) }
    }

    func type(_ text: String) {
        cancelTimers()
        guard let level = levels.last, case let .search(row?) = keyboard.type(text, at: clock.now, entries: level.entries, selected: level.selected) else { return }
        select(row)
    }

    func press(_ press: LoomMenuKeyPress) {
        cancelTimers()
        guard let level = levels.last else { return }
        switch action(press, on: level) {
        case let .select(row): select(row)
        case let .activate(row):
            select(row)
            activate(levels.count - 1, row, byPointer: false)
        case let .back(row):
            levels.removeLast()
            select(row)
        case let .shortcut(key):
            guard let row = LoomMenuNavigation.keyEquivalent(level.entries, key: key) else { return }
            select(row)
            activate(levels.count - 1, row, byPointer: false)
        case .close: finish(nil)
        default: break
        }
    }

    func update(_ items: [Item]) {
        cancelTimers()
        pointer = nil
        guard !items.isEmpty else { return finish(nil) }
        var items = items, updated: [Level] = []
        for (index, old) in levels.enumerated() {
            var parentRow: Int?
            if index > 0 {
                guard let parent = levels[index - 1].selected ?? old.parentRow, levels[index - 1].rows.indices.contains(parent) else { break }
                let id = levels[index - 1].rows[parent].item.id
                guard let row = items.firstIndex(where: { $0.id == id && !$0.children.isEmpty }) else { break }
                parentRow = row
                items = items[row].children
            }
            var level = measure(items, parentRow: parentRow)
            let x = max(CGFloat(Self.margin), min(size.width - level.frame.width - CGFloat(Self.margin), rightToLeft ? old.frame.maxX - level.frame.width : old.frame.minX))
            level.frame.origin = CGPoint(x: x, y: max(CGFloat(Self.margin), min(size.height - level.frame.height - CGFloat(Self.margin), old.frame.minY)))
            level.scroll = min(old.scroll, level.overflow)
            level.selected = old.selected.flatMap { row in items.firstIndex { $0.id == old.rows[row].item.id && $0.entry.enabled } }
            level.loadedMoreCount = old.rows.count == level.rows.count ? old.loadedMoreCount : nil
            updated.append(level)
        }
        levels = updated
        if let active = activeSlider {
            if levels.indices.contains(active.level),
               let row = levels[active.level].rows.firstIndex(where: { $0.item.id == active.id && $0.item.slider != nil }),
               let slider = levels[active.level].rows[row].item.slider {
                activeSlider = (active.level, row, active.id, slider, active.value)
                sliderValues = [active.id: active.value]
            } else {
                activeSlider = nil
                sliderValues = [:]
                latestSlide = nil
            }
        } else {
            sliderValues = [:]
            latestSlide = nil
        }
        hoveredStrip = nil
        hoveredSlider = nil
    }

    func finish(_ value: Value?) {
        cancelTimers()
        activeSlider = nil
        let done = done
        self.done = nil
        done?(value)
    }

    func accessNodes(for screen: Screen) -> [Access.Node] {
        levels.indices.flatMap { index in levels[index].rows.indices.flatMap { accessNodes(of: $0, in: index, for: screen) } }
    }

    private func accessNodes(of row: Int, in index: Int, for screen: Screen) -> [Access.Node] {
        let level = levels[index], item = level.rows[row].item, entry = item.entry
        guard !entry.separator else { return [] }
        func node(_ role: Access.Role, _ label: String, _ allowed: Access.Allowed = [], tile: Int = 0, picking choice: Value? = nil) -> Access.Node {
            Access.Node(element: screen.runtime.root, screen: screen, part: UInt32(truncatingIfNeeded: tile << 24 | index << 16 | row), role: role, frame: level.frame(of: row), label: label,
                        allowed: allowed.union(.reveal), panel: self) { [weak self] action, value in
                self?.perform(action, value, on: item.id, at: index, row, picking: choice)
            }
        }
        if !item.strip.isEmpty {
            return zip(item.strip, level.stripTileRects(of: row, rightToLeft: rightToLeft)).enumerated().compactMap { tile, place in
                guard place.0.id != .null else { return nil }
                let name = [place.0.label, place.0.id.text, place.0.source].first { !$0.isEmpty } ?? ""
                var button = node(.button, name, .press, tile: tile, picking: place.0.id)
                button.frame = place.1
                return button
            }
        }
        if let slider = item.slider {
            var control = node(.slider, entry.title, [.adjust, .edit])
            control.enabled = entry.enabled
            let shown = sliderValue(for: item, slider: slider)
            (control.value, control.range) = (slider.spoken(shown), (shown, slider.min, slider.max))
            return [control]
        }
        if entry.inert {
            let title = item.follow.flatMap { suffix in latestSlide.map { Slider.formatTenths($0, suffix: suffix) } } ?? entry.title
            return [node(.text, [title, item.detail].filter { !$0.isEmpty }.joined(separator: ", "))]
        }
        var command = node(.menuItem, entry.title, entry.picksWithSubmenu ? [.press, .menu] : .press)
        (command.value, command.help, command.enabled) = (item.detail, Self.shortcut(entry.key), entry.enabled)
        command.on = isChecked(item) ? true : nil
        command.focused = index == levels.count - 1 && level.selected == row
        return [command]
    }

    private func perform(_ action: Access.Action, _ value: Double, on id: Value, at index: Int, _ row: Int, picking choice: Value?) {
        guard levels.indices.contains(index), levels[index].rows.indices.contains(row), levels[index].rows[row].item.id == id else { return }
        cancelTimers()
        let item = levels[index].rows[row].item
        switch action {
        case .press:
            if let choice { finish(choice) } else { activate(index, row, byPointer: item.entry.picksWithSubmenu) }
        case .menu: if item.entry.picksWithSubmenu { activate(index, row, byPointer: false) }
        case .reveal:
            let before = levels[index].scroll
            levels[index].reveal(row)
            if levels[index].scroll != before { scrolled(index) }
        case .increment, .decrement, .edit:
            guard let slider = item.slider, item.entry.enabled, action != .edit || value.isFinite else { return }
            let shown = sliderValue(for: item, slider: slider), step = (slider.max - slider.min) / 20
            let next = min(slider.max, max(slider.min, action == .edit ? value : action == .increment ? shown + step : shown - step))
            guard next != shown else { return }
            sliderValues[id] = next
            latestSlide = next
            onSlide?(item, slider, next, true)
        default: break
        }
    }
}

extension Painter {
    func paint(_ menu: HostMenu, over root: Element, on canvas: Canvas) {
        let line = palette.ink(.token("separator"), "separator"), text = palette.ink(.token("text"), "text")
        let side = HostMenu.inset + HostMenu.side
        for (levelIndex, level) in menu.levels.enumerated() {
            let frame = level.frame, radii = Radii(HostMenu.corner).clamped(frame.size)
            if !glassPanel(level, over: root, on: canvas) {
                canvas.shadow(frame, radius: radii.tl, dx: 0, dy: 3, blur: 14, Ink(0, 0, 0, 0.24))
                canvas.fill(frame, radii, palette.ink(.token("card"), "card").opaque(1), border: 0.5, borderInk: line)
            }
            canvas.clipping(frame.insetBy(dx: 0, dy: 1), Radii()) { canvas in
                for (index, row) in level.rows.enumerated() {
                    let place = level.frame(of: index)
                    guard place.intersects(frame) else { continue }
                    if row.item.entry.separator {
                        canvas.fill(CGRect(x: place.minX + CGFloat(side), y: place.midY - 0.5, width: place.width - CGFloat(side) * 2, height: 1), line)
                        continue
                    }
                    if !row.item.strip.isEmpty {
                        paintStripRow(menu, level: level, levelIndex: levelIndex, rowIndex: index, on: canvas)
                        continue
                    }
                    if let slider = row.item.slider {
                        paintSliderRow(menu, slider: slider, item: row.item, level: level, levelIndex: levelIndex, rowIndex: index, place: place, on: canvas)
                        continue
                    }
                    if let follow = row.item.follow {
                        paintFollowRow(menu, row: row, suffix: follow, place: place, on: canvas)
                        continue
                    }
                    guard let title = row.title else { continue }
                    if level.selected == index { canvas.fill(place.insetBy(dx: CGFloat(HostMenu.inset), dy: 1), Radii(7), text.faded(0.1)) }
                    func x(_ from: Double, _ width: CGFloat) -> Double {
                        menu.rightToLeft ? Double(place.maxX) - from - Double(width) : Double(place.minX) + from
                    }
                    var end = Double(place.width) - side
                    if !row.item.children.isEmpty {
                        let middle = Double(place.midY), tip = x(end, 0), back = menu.rightToLeft ? 4.0 : -4.0
                        loom_path_begin()
                        canvas.move(tip + back, middle - 4)
                        canvas.line(tip, middle)
                        canvas.line(tip + back, middle + 4)
                        loom_path_stroke(text.faded(row.item.entry.enabled ? 0.6 : 0.3).packed, Float(1.5 * canvas.t.magnitude), 1, 1)
                        end -= 23
                    }
                    if menu.isChecked(row.item) {
                        let middle = Double(place.midY), left = x(end - 9, 9)
                        loom_path_begin()
                        canvas.move(left, middle)
                        canvas.line(left + 3, middle + 3.5)
                        canvas.line(left + 9, middle - 4)
                        loom_path_stroke(palette.ink(.token("accent"), "accent").faded(row.item.entry.enabled ? 1 : 0.4).packed, Float(1.5 * canvas.t.magnitude), 1, 1)
                        end -= 23
                    }
                    if let key = row.key {
                        canvas.text(key, x: x(end - Double(key.size.width), key.size.width), y: Double(place.midY - key.size.height / 2), width: Double(key.size.width), align: .start)
                        end -= Double(key.size.width) + 20
                    }
                    if let accessory = row.item.accessory {
                        end -= accessory.gap
                        switch accessory.kind {
                        case .text:
                            if let acc = row.accessoryText {
                                let aw = max(16.0, Double(acc.size.width).rounded(.up) + 8)
                                let box = CGRect(x: x(end - aw, CGFloat(aw)), y: Double(place.midY) - 8, width: aw, height: 16)
                                canvas.fill(box, Radii(8), palette.ink(.token("accent"), "accent"))
                                canvas.text(acc, x: Double(box.midX - acc.size.width / 2), y: Double(box.midY - acc.size.height / 2), width: Double(acc.size.width), align: .start)
                            }
                        case let .spinner(color, sz):
                            let box = CGRect(x: x(end - Double(sz.width), sz.width), y: Double(place.midY - sz.height / 2), width: Double(sz.width), height: Double(sz.height))
                            spinnerFins(canvas, box, palette.ink(color, "secondary"))
                        }
                    }
                    var y = place.midY - (title.size.height + (row.detail?.size.height ?? 0)) / 2
                    if let rich = row.richTitle {
                        let rowInk = !row.item.entry.enabled ? palette.ink(.token("secondary"), "secondary") : row.item.destructive ? palette.ink(.token("red"), "red") : text
                        draw(rich, at: CGPoint(x: x(side, rich.block.size.width), y: Double(y)), current: rowInk, on: canvas)
                        y += rich.block.size.height
                    } else {
                        canvas.text(title, x: x(side, title.size.width), y: Double(y), width: Double(title.size.width), align: .start)
                        y += title.size.height
                    }
                    if let detail = row.detail {
                        canvas.text(detail, x: x(side, detail.size.width), y: Double(y), width: Double(detail.size.width), align: .start)
                    }
                }
            }
        }
    }

    private func paintMenuIcon(_ name: String, in rect: CGRect, tint: Ink, on canvas: Canvas) {
        if !name.hasPrefix("lottie:") {
            if art?(name, canvas, rect) == true || hosted(name, canvas, rect, Radii(), mode: "fit", tint: tint) { return }
            if images.art(name) == nil, !name.hasPrefix("icon.") {
                return draw("lottie:" + name, canvas, rect, Radii(), mode: "fit", current: tint, tint: tint)
            }
        }
        draw(name, canvas, rect, Radii(), mode: "fit", current: tint, tint: tint)
    }

    private func paintStripRow(_ menu: HostMenu, level: HostMenu.Level, levelIndex: Int, rowIndex: Int, on canvas: Canvas) {
        let tiles = level.rows[rowIndex].item.strip
        let rects = level.stripTileRects(of: rowIndex, rightToLeft: menu.rightToLeft)
        let text = palette.ink(.token("text"), "text")
        for (tileIndex, (tile, cell)) in zip(tiles, rects).enumerated() {
            if let hot = menu.hoveredStrip, hot.level == levelIndex, hot.row == rowIndex, hot.tile == tileIndex {
                canvas.fill(cell, Radii(7), text.faded(0.1))
            }
            let artRect = CGRect(x: Double(cell.midX) - tile.size / 2, y: Double(cell.midY) - tile.size / 2, width: tile.size, height: tile.size)
            switch tile.kind {
            case .media: media(tile.source, canvas, artRect, Radii(), mode: "fit")
            case .image: draw(tile.source, canvas, artRect, Radii(), mode: "fit", current: text, tint: nil)
            case .icon: paintMenuIcon(tile.source, in: artRect, tint: text, on: canvas)
            }
        }
    }

    private func paintSliderRow(_ menu: HostMenu, slider: HostMenu.Slider, item: HostMenu.Item, level: HostMenu.Level, levelIndex: Int, rowIndex: Int, place: CGRect, on canvas: Canvas) {
        let text = palette.ink(.token("text"), "text")
        if let hot = menu.hoveredSlider, hot.level == levelIndex, hot.row == rowIndex {
            canvas.fill(place.insetBy(dx: CGFloat(HostMenu.inset), dy: 1), Radii(7), text.faded(0.1))
        }
        let value = menu.sliderValue(for: item, slider: slider), frac = slider.fraction(value), midFrac = slider.fraction(slider.middle)
        let track = level.sliderTrack(of: rowIndex, slider: slider, rightToLeft: menu.rightToLeft)
        func x(_ from: Double, _ width: Double) -> Double {
            menu.rightToLeft ? Double(place.maxX) - from - width : Double(place.minX) + from
        }
        func trackX(_ f: Double) -> Double {
            menu.rightToLeft ? Double(track.maxX) - f * Double(track.width) : Double(track.minX) + f * Double(track.width)
        }
        if slider.isSpeed {
            let gauge = CGRect(x: x(HostMenu.inset + HostMenu.side, 18), y: Double(place.midY) - 9, width: 18, height: 18)
            paintSpeedGauge(fraction: frac, in: gauge, ink: text, on: canvas)
            let bar = CGRect(x: Double(track.minX), y: Double(place.midY) - 2, width: Double(track.width), height: 4)
            canvas.fill(bar, Radii(2), text.faded(0.35))
            let fillW = Double(track.width) * frac
            if fillW > 0 {
                let fillRect = CGRect(x: menu.rightToLeft ? Double(bar.maxX) - fillW : Double(bar.minX), y: Double(bar.minY), width: fillW, height: 4)
                canvas.fill(fillRect, Radii(2), text)
            }
            canvas.fill(CGRect(x: trackX(midFrac) - 1, y: Double(place.midY) - 4, width: 2, height: 8), Radii(1), text.faded(0.85))
            canvas.fill(CGRect(x: trackX(frac) - 6, y: Double(place.midY) - 6, width: 12, height: 12), Radii(6), text)
            let label = HostMenu.Slider.formatTenths(value, suffix: "x")
            let face = Face(family: Palette.rounded, size: 13, weight: Palette.weight("semibold"), tabular: true)
            let block = type.line(label, face, text)
            let lx = x(Double(place.width) - HostMenu.inset - HostMenu.side - 34, 34)
            canvas.text(block, x: menu.rightToLeft ? lx : lx + 34 - Double(block.size.width), y: Double(place.midY - block.size.height / 2), width: Double(block.size.width), align: .start)
        } else {
            let iconRect = CGRect(x: x(HostMenu.inset + 11, 18), y: Double(place.midY) - 9, width: 18, height: 18)
            let iconName = value > slider.min ? slider.icon : slider.iconOff
            if !iconName.isEmpty { paintMenuIcon(iconName, in: iconRect, tint: text, on: canvas) }
            let lineInk = palette.ink(.token("separator"), "separator")
            canvas.fill(CGRect(x: Double(track.minX), y: Double(place.midY) - 1, width: Double(track.width), height: 2), lineInk)
            for tick in [0.0, midFrac, 1.0] {
                canvas.fill(CGRect(x: trackX(tick) - 1, y: Double(place.midY) - 3, width: 2, height: 6), Radii(1), lineInk)
            }
            canvas.fill(CGRect(x: trackX(frac) - 3, y: Double(place.midY) - 5, width: 6, height: 10), Radii(3), text)
        }
    }

    private func paintSpeedGauge(fraction: Double, in rect: CGRect, ink: Ink, on canvas: Canvas) {
        let cx = Double(rect.midX), cy = Double(rect.midY), stroke = Float(1.5 * canvas.t.magnitude)
        canvas.fill(rect, Radii(9), nil, border: 1.5, borderInk: ink)
        let angle = (fraction * 180 - 90) * Double.pi / 180
        loom_path_begin()
        canvas.move(cx, cy)
        canvas.line(cx + sin(angle) * 6, cy - cos(angle) * 6)
        loom_path_stroke(ink.faded(canvas.alpha).packed, stroke, 1, 1)
        canvas.fill(CGRect(x: cx - 1.75, y: cy - 1.75, width: 3.5, height: 3.5), Radii(1.75), ink)
    }

    private func paintFollowRow(_ menu: HostMenu, row: HostMenu.Row, suffix: String, place: CGRect, on canvas: Canvas) {
        let text = palette.ink(.token("text"), "text")
        let shown: TextBlock
        if let live = menu.latestSlide {
            let face = Face(family: Palette.rounded, size: 13, weight: Palette.weight("semibold"), tabular: true)
            shown = type.line(HostMenu.Slider.formatTenths(live, suffix: suffix), face, text)
        } else if let title = row.title {
            shown = title
        } else {
            return
        }
        canvas.text(shown, x: Double(place.midX - shown.size.width / 2), y: Double(place.midY - shown.size.height / 2), width: Double(shown.size.width), align: .start)
    }
}

extension Painter {
    private func glassPanel(_ level: HostMenu.Level, over root: Element, on canvas: Canvas) -> Bool {
        guard glass.enabled, let zoom = canvas.t.zoom else { return false }
        let dark = palette.isDark, frame = level.frame, radii = Radii(HostMenu.corner).clamped(frame.size)
        var look = GlassLook()
        look.dark = dark
        look.keyWindow = glass.keyWindow()
        look.radius = CGFloat(radii.tl)
        guard glass.glass([GlassMember(element: root, rect: canvas.t.unzoomed(zoom).bounds(frame), look: look)], id: ObjectIdentifier(level.panel), spacing: nil, zoom: zoom, opacity: canvas.alpha) else { return false }
        canvas.fill(frame, radii, palette.ink(.token("background"), "background").opaque(0.35), border: 1, borderInk: Ink(1, 1, 1, dark ? 0.1 : 0.5))
        canvas.fill(frame.insetBy(dx: -0.5, dy: -0.5), Radii(radii.tl + 0.5), nil, border: 0.5, borderInk: Ink(0, 0, 0, dark ? 0.85 : 0.2))
        return true
    }
}

extension Screen {
    var top: Screen { enclosing?.top ?? self }

    private func menuAnchorRect(id: String) -> CGRect? {
        func find(_ e: Element) -> Element? {
            if e.style.hidden { return nil }
            if e.style.id == id { return e }
            for c in e.children where e.hostsChosenAlternative(c) {
                if let hit = find(c) { return hit }
            }
            return nil
        }
        guard let target = find(runtime.root) else { return nil }
        return layer(target).then(placement).bounds(CGRect(origin: .zero, size: target.layerFrame.size))
    }

    @discardableResult
    func showMenu(_ values: [Value], placement: HostMenu.Placement? = nil, covering: CGRect? = nil, hover: ((Value) -> Void)? = nil,
                  slide: ((HostMenu.Item, HostMenu.Slider, Double, Bool) -> Void)? = nil, more: ((Value) -> Void)? = nil,
                  picked: @escaping (Value?) -> Void) -> Bool {
        let top = top
        let button = menuButton.map { ($0, HostMenu.Placement(trailingAnchor: "", anchorX: Double($0.width), anchorY: Double($0.height))) }
        let spot = placement.flatMap { wanted in menuAnchorRect(id: wanted.trailingAnchor).map { ($0, wanted) } } ?? button
        guard let menu = HostMenu(HostMenu.Item.read(values), from: self, at: self.placement.apply(menuPoint), anchor: spot?.0, placement: spot?.1, covering: covering,
                                  in: top.viewport, type: top.type, clock: top.clock, hover: hover, slide: slide, more: more, done: { [weak top] value in
            top?.painter.hostMenu = nil
            loom_host_redraw()
            picked(value)
        }) else { return false }
        top.present(menu)
        return true
    }

    func updateMenu(_ values: [Value]) {
        guard let menu = top.hostMenu, menu.opener === self else { return }
        menu.update(HostMenu.Item.read(values))
        loom_host_redraw()
    }

    var hostMenu: HostMenu? { painter.hostMenu as? HostMenu }

    func closeStaleMenu() {
        let active = Screen.isWindowActive(), left = wasActive && !active
        wasActive = active
        if left {
            closeEditMenus()
            cancelTabs()
        }
        guard let menu = painter.hostMenu, left && !menu.staysInBackground || menu.opener.map(contains) != true else { return }
        menu.finish(nil)
    }

    private func cancelTabs() {
        if painter.tabs?.cancel(self) == true { loom_host_redraw() }
        nestedScreens.forEach { $0.cancelTabs() }
    }

    func closeEditMenus() {
        if painter.menu != nil {
            painter.menu = nil
            loom_host_redraw()
        }
        nestedScreens.forEach { $0.closeEditMenus() }
    }

    private func contains(_ screen: Screen) -> Bool { screen === self || nestedScreens.contains { $0.contains(screen) } }

    static func implementMenu(in registry: LoomLibraries) {
        if registry.function("ui.menu", kind: .action) != nil {
            registry.implementAction("ui.menu") { arguments, call in
                guard let screen = call.renderer as? Screen, arguments.count > 1, let items = arguments[1].asList else { return }
                let hoverName = arguments.count > 2 ? arguments[2].text : ""
                let options = arguments.count > 3 ? arguments[3].fields : nil
                let slideName = options?["slide"]?.asString.flatMap { $0.isEmpty ? nil : $0 }
                let moreName = options?["more"]?.asString.flatMap { $0.isEmpty ? nil : $0 }
                let hover: ((Value) -> Void)? = hoverName.isEmpty ? nil : { call.send(hoverName, [$0]) }
                let slide: (HostMenu.Item, HostMenu.Slider, Double, Bool) -> Void = { item, slider, value, final in
                    if let slideName {
                        call.send(slideName, [item.id, .double(value), .bool(final)])
                    } else if let event = slider.onChange {
                        call.send(event, [.double(value), .bool(final)])
                    }
                }
                let more: ((Value) -> Void)? = moreName.map { name in { call.send(name, [$0]) } }
                let shown = screen.showMenu(items, placement: options.flatMap(HostMenu.Placement.parse), hover: hover, slide: slide, more: more) { value in
                    if let value { call.send(arguments[0].text, [value]) }
                    if let close = options?["close"]?.asString, !close.isEmpty { call.send(close, []) }
                }
                if shown, let open = options?["open"]?.asString, !open.isEmpty { call.send(open, []) }
            }
        }
        if registry.function("ui.menu", kind: .async) != nil {
            registry.implementAsync("ui.menu") { arguments, call in
                call.waiveTimeout()
                guard let screen = call.renderer as? Screen, let items = arguments.first?.asList else { return call.reply(.null) }
                let slide: (HostMenu.Item, HostMenu.Slider, Double, Bool) -> Void = { _, slider, value, final in
                    if let event = slider.onChange { call.send(event, [.double(value), .bool(final)]) }
                }
                guard screen.showMenu(items, slide: slide, picked: { call.reply($0 ?? .null) }) else { return call.reply(.null) }
            }
        }
        if registry.function("ui.menuUpdate", kind: .action) != nil {
            registry.implementAction("ui.menuUpdate") { arguments, call in
                if let items = arguments.first?.asList { (call.renderer as? Screen)?.updateMenu(items) }
            }
        }
    }
}
