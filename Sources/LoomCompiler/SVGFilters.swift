import Foundation
import LoomGeometry
import LoomCore

struct SVGFilter {
    var effect = VectorEffect()
    var chain: [XMLElement] = []
}

private struct SVGFilterShade {
    enum Kind { case plain, cutOut, inner }

    var kind = Kind.plain
    var isSolid = false
    var dx: Double = 0
    var dy: Double = 0
    var blur: Double = 0
    var color: UInt32 = 0x0000_00ff
    var showsSource = false

    var isBase: Bool { kind == .plain && dx == 0 && dy == 0 && blur == 0 && color & 0xff == 0xff }

    var shadow: VectorShadow {
        var out = VectorShadow()
        (out.dx, out.dy, out.blur, out.color) = (Float(dx), Float(dy), Float(blur), color)
        (out.isInner, out.isCutOut, out.isSolid) = (kind == .inner, kind == .cutOut, isSolid)
        return out
    }
}

private enum SVGFilterImage {
    case flood(UInt32)
    case shade(SVGFilterShade)
    case picture([SVGFilterShade?], blur: Double)

    static let source = SVGFilterImage.picture([nil], blur: 0)

    var isEmpty: Bool {
        switch self {
        case let .flood(color): return color & 0xff == 0
        case let .shade(shade): return shade.color & 0xff == 0
        case let .picture(layers, _): return layers.isEmpty
        }
    }

    var shape: SVGFilterShade? {
        switch self {
        case let .shade(shade): return shade
        case let .picture(layers, blur): 
            guard layers.count == 1, layers[0] == nil, blur == 0 else { return nil }
            var shade = SVGFilterShade()
            shade.showsSource = true
            return shade
        case .flood: return nil
        }
    }

    var layers: [SVGFilterShade?]? {
        switch self {
        case let .shade(shade): return [shade]
        case let .picture(layers, blur): return blur == 0 ? layers : nil
        case let .flood(color): return color & 0xff == 0 ? [] : nil
        }
    }

    func over(_ below: SVGFilterImage) -> SVGFilterImage? {
        if below.isEmpty { return self }
        if isEmpty { return below }
        guard let top = layers, let bottom = below.layers, top.count + bottom.count <= VectorEffect.maxShadows + 1 else { return nil }
        return .picture(bottom + top, blur: 0)
    }

    var effect: VectorEffect? {
        guard let layers = layers ?? { if case let .picture(layers, _) = self { return layers } else { return nil } }() else { return nil }
        var out = VectorEffect()
        if case let .picture(_, blur) = self { out.blur = Float(blur) }
        let place = layers.firstIndex { $0 == nil }
        guard layers.filter({ $0 == nil }).count <= 1, layers.count <= VectorEffect.maxShadows + 1 else { return nil }
        for (index, layer) in layers.enumerated() {
            guard let layer else { continue }
            guard !layer.showsSource else { return nil }
            let isAbove = place.map { index > $0 } ?? false
            guard isAbove == (layer.kind == .inner) || place == nil && layer.kind != .inner else { return nil }
            out.shadows.append(layer.shadow)
        }
        out.drawsSource = place != nil
        return out
    }
}

private struct SVGFilterReader {
    let filter: XMLElement
    var results: [String: SVGFilterImage] = [:]
    var last = SVGFilterImage.source
    var blursInLinear = false

    init(_ filter: XMLElement) { self.filter = filter }

    func attribute(_ e: XMLElement, _ name: String) -> String? {
        guard let style = e.attrs[.style] else { return e.attrs[name]?.trimmed(newlines: true) }
        for part in style.split(separator: ";") {
            let pair = part.split(separator: ":", maxSplits: 1).map { String($0).trimmed(newlines: true) }
            if pair.count == 2, pair[0].lowercased() == name { return pair[1] }
        }
        return e.attrs[name]?.trimmed(newlines: true)
    }

    func input(_ e: XMLElement, _ name: String = "in") -> SVGFilterImage {
        guard let reference = attribute(e, name) else { return last }
        switch reference {
        case "SourceGraphic": return .source
        case "SourceAlpha": return .shade(SVGFilterShade())
        case "BackgroundImage", "BackgroundAlpha": return .flood(0)
        default: return results[reference] ?? last
        }
    }

    func isLinear(_ e: XMLElement) -> Bool {
        switch attribute(e, "color-interpolation-filters")?.lowercased() {
        case "srgb": return false
        case "linearrgb", "auto": return true
        default: return e === filter || isLinear(filter)
        }
    }

    func currentColor(_ e: XMLElement) -> UInt32? {
        for node in [e, filter] {
            guard let raw = attribute(node, "color"), raw.trimmed().lowercased() != "currentcolor" else { continue }
            return SVGBuilder.color(raw, current: nil)
        }
        return nil
    }

    func flood(_ e: XMLElement) -> UInt32? {
        guard let color = SVGBuilder.color(attribute(e, "flood-color") ?? "black", current: currentColor(e)) else { return nil }
        let opacity = SVGBuilder.fraction(attribute(e, "flood-opacity") ?? "1") ?? 1
        return color & 0xffff_ff00 | UInt32((Float(color & 0xff) * opacity).rounded())
    }

    func deviation(_ e: XMLElement) -> Double? {
        let values = SVGBuilder.numbers(attribute(e, "stdDeviation") ?? "0")
        guard let first = values.first, first >= 0, first.isFinite, abs(first - (values.count > 1 ? values[1] : first)) <= first * 0.01 else { return nil }
        return first
    }

    mutating func read() -> SVGFilterImage? {
        for step in filter.children where step.name.hasPrefix("fe") {
            guard ["x", "y", "width", "height"].allSatisfy({ step.attrs[$0] == nil }), let image = image(of: step) else { return nil }
            last = image
            if let name = attribute(step, "result") { results[name] = image }
        }
        return last
    }

    mutating func image(of step: XMLElement) -> SVGFilterImage? {
        switch step.name {
        case "feFlood": return flood(step).map { .flood($0) }
        case "feOffset":
            let dx = number(step, "dx"), dy = number(step, "dy")
            if dx == 0, dy == 0 { return input(step) }
            guard var shade = input(step).shape, shade.kind == .plain else { return nil }
            (shade.dx, shade.dy) = (shade.dx + dx, shade.dy + dy)
            return .shade(shade)
        case "feGaussianBlur":
            guard let deviation = deviation(step) else { return nil }
            let image = input(step)
            if deviation == 0 || image.isEmpty { return image }
            switch image {
            case var .shade(shade):
                guard shade.kind == .plain else { return nil }
                shade.blur = hypot(shade.blur, deviation)
                return .shade(shade)
            case let .picture(layers, blur):
                blursInLinear = isLinear(step)
                return .picture(layers, blur: hypot(blur, deviation))
            case .flood: return nil
            }
        case "feColorMatrix": return recolored(step)
        case "feComposite": return composite(step)
        case "feBlend":
            guard ["normal", nil].contains(attribute(step, "mode")?.lowercased()) || input(step, "in2").isEmpty else { return nil }
            return input(step).over(input(step, "in2"))
        case "feMerge":
            var out = SVGFilterImage.flood(0)
            for node in step.children where node.name == "feMergeNode" {
                guard let next = input(node).over(out) else { return nil }
                out = next
            }
            return out
        case "feDropShadow":
            guard let color = flood(step), let deviation = deviation(step), var shade = input(step).shape, shade.isBase else { return nil }
            (shade.dx, shade.dy, shade.blur, shade.color, shade.showsSource) = (number(step, "dx", 2), number(step, "dy", 2), attribute(step, "stdDeviation") == nil ? 2 : deviation, color, false)
            return input(step).over(.shade(shade))
        default: return nil
        }
    }

    func number(_ e: XMLElement, _ name: String, _ fallback: Double = 0) -> Double {
        guard let value = attribute(e, name).flatMap({ Double($0) }), value.isFinite, abs(value) < 1e5 else { return fallback }
        return value
    }

    func recolored(_ step: XMLElement) -> SVGFilterImage? {
        let values = SVGBuilder.numbers(attribute(step, "values") ?? "")
        let source = input(step)
        if source.isEmpty { return .flood(0) }
        guard ["matrix", nil].contains(attribute(step, "type")), values.count == 20, var shade = source.shape else { return nil }
        var isBlack = false
        if case .shade = source { isBlack = shade.color & 0xffff_ff00 == 0 }
        guard [0, 5, 10].allSatisfy({ row in (0..<3).allSatisfy { isBlack || values[row + $0] == 0 } && values[row + 3] == 0 }),
              (15..<18).allSatisfy({ isBlack || values[$0] == 0 }), values[19] == 0, values[18] >= 0 else { return nil }
        let isLinear = isLinear(step)
        let shades: [Float] = [4, 9, 14].map { index in
            let value = Float(min(1, max(0, values[index])))
            guard isLinear else { return value }
            let power: Float = 1.055 * pow(value, 1 / 2.4)
            return value <= 0.0031308 ? value * 12.92 : power - 0.055
        }
        var strength = Float(shade.color & 0xff) / 255 * Float(values[18])
        if strength > 1.001 {
            guard strength >= 10, shade.isBase else { return nil }
            (shade.isSolid, strength) = (true, 1)
        }
        let bytes: [UInt32] = (shades + [min(1, strength)]).map { UInt32(($0 * 255).rounded()) }
        shade.showsSource = false
        shade.color = bytes[0] << 24 | bytes[1] << 16 | bytes[2] << 8 | bytes[3]
        return .shade(shade)
    }

    func composite(_ step: XMLElement) -> SVGFilterImage? {
        let top = input(step), below = input(step, "in2")
        func factor(_ name: String) -> Double { number(step, name) }
        switch attribute(step, "operator")?.lowercased() ?? "over" {
        case "over": return top.over(below)
        case "in":
            if case let .flood(color) = top, var shade = below.shape {
                let alpha = UInt32((Float(shade.color & 0xff) * Float(color & 0xff) / 255).rounded())
                (shade.color, shade.showsSource) = (color & 0xffff_ff00 | alpha, false)
                return .shade(shade)
            }
            return top.isEmpty || below.isEmpty ? .flood(0) : nil
        case "out":
            guard var first = top.shape, let second = below.shape else { return nil }
            if second.isBase, first.kind == .plain, !first.isBase {
                (first.kind, first.isSolid) = (.cutOut, first.isSolid || second.isSolid)
                return .shade(first)
            }
            guard first.isBase, second.kind == .plain else { return nil }
            return inner(second, in: first)
        case "arithmetic":
            guard factor("k1") == 0, factor("k2") == -1, factor("k3") == 1, factor("k4") == 0,
                  let first = top.shape, let second = below.shape, first.kind == .plain, second.isBase else { return nil }
            return inner(first, in: second)
        default: return nil
        }
    }

    func inner(_ moved: SVGFilterShade, in base: SVGFilterShade) -> SVGFilterImage {
        var out = moved
        (out.kind, out.isSolid, out.color, out.showsSource) = (.inner, base.isSolid, base.color, moved.showsSource || base.showsSource)
        return .shade(out)
    }
}

extension SVGBuilder {
    mutating func filters(_ raw: String, current: UInt32?) -> [SVGFilter]? {
        let value = raw.trimmed(newlines: true)
        guard value.lowercased() != "none", !value.isEmpty else { return [] }
        var out: [SVGFilter] = [], rest = Substring(value)
        while let open = rest.firstIndex(of: "("), let close = Self.closing(rest, open) {
            let name = rest[..<open].lowercased().trimmed(newlines: true), body = String(rest[rest.index(after: open)..<close])
            guard let filter = name == "url" ? reference("url(\(body))") : function(name, body, current: current) else { return nil }
            out.append(filter)
            rest = rest[rest.index(after: close)...]
        }
        return String(rest).trimmed(newlines: true).isEmpty ? out : nil
    }

    private static func closing(_ text: Substring, _ open: Substring.Index) -> Substring.Index? {
        var depth = 0
        for index in text[open...].indices {
            if text[index] == "(" { depth += 1 }
            if text[index] == ")" { depth -= 1 }
            if depth == 0 { return index }
        }
        return nil
    }

    private func function(_ name: String, _ body: String, current: UInt32?) -> SVGFilter? {
        var filter = SVGFilter()
        switch name {
        case "blur":
            guard let blur = body.trimmed().isEmpty ? 0 : length(body, axis: 2), blur >= 0, !body.contains("%") else { return nil }
            filter.effect.blur = Float(blur)
        case "drop-shadow":
            var lengths: [Double] = [], color: UInt32?
            var rest = Substring(body.trimmed())
            while !rest.isEmpty {
                var depth = 0
                let end = rest.firstIndex { character in
                    depth += character == "(" ? 1 : character == ")" ? -1 : 0
                    return depth == 0 && character.isWhitespace
                } ?? rest.endIndex
                let part = String(rest[..<end])
                if let value = length(part, axis: 2), !part.contains("%") { lengths.append(value) } else if color == nil, let paint = Self.color(part, current: current) { color = paint } else { return nil }
                rest = rest[end...].drop { $0.isWhitespace }
            }
            guard (2...3).contains(lengths.count), lengths.count == 2 || lengths[2] >= 0 else { return nil }
            let ink = color ?? current ?? 0x0000_00ff
            var shadow = VectorShadow()
            (shadow.dx, shadow.dy, shadow.blur, shadow.color) = (Float(lengths[0]), Float(lengths[1]), lengths.count == 3 ? Float(lengths[2]) : 0, ink)
            filter.effect.shadows = [shadow]
        default: return nil
        }
        return filter
    }

    private mutating func reference(_ raw: String) -> SVGFilter? {
        guard let target = reference(raw, kind: "filter") else { return nil }
        if let known = readFilters[ObjectIdentifier(target)] { return known }
        let filter = read(target)
        readFilters[ObjectIdentifier(target)] = .some(filter)
        return filter
    }

    private func filterChain(_ target: XMLElement) -> [XMLElement] {
        var chain = [target]
        while chain.count < 16, let last = chain.last,
              let next = [.href, .xlinkHref].compactMap({ last.attrs[$0] }).first.flatMap({ ids[String($0.dropFirst())] }),
              next.name == "filter", !chain.contains(where: { $0 === next }) {
            chain.append(next)
        }
        return chain
    }

    private func read(_ target: XMLElement) -> SVGFilter? {
        let chain = filterChain(target)
        guard chain.compactMap({ $0.attrs["primitiveUnits"] }).first != "objectBoundingBox" else { return nil }
        guard let steps = chain.first(where: { !$0.children.isEmpty }) else {
            var nothing = VectorEffect()
            nothing.drawsSource = false
            return SVGFilter(effect: nothing, chain: chain)
        }
        var reader = SVGFilterReader(steps)
        guard let image = reader.read(), var effect = image.effect else { return nil }
        effect.isLinear = reader.blursInLinear
        return SVGFilter(effect: effect, chain: chain)
    }

    mutating func usableFilters(_ raw: String, current: UInt32?) -> [SVGFilter]? {
        guard raw.trimmed(newlines: true).lowercased() != "none" else { return nil }
        guard let filters = filters(raw, current: current) else {
            warn("filters other than blur and shadows are ignored")
            return nil
        }
        guard !filters.isEmpty else { return nil }
        guard expandsPaints else {
            warn("filters need more than the limits allow and are ignored")
            return nil
        }
        hasExpandedPaints = true
        return filters
    }

    @inline(never)
    mutating func drawFiltered(_ e: XMLElement, _ filters: [SVGFilter], isRoot: Bool, style: SVGStyle, at place: CGAffineTransform, opacity: Float, clips: [Int32]) throws {
        let used = clips.filter { $0 >= 0 }
        var groups: [Int] = []
        defer { groups.reversed().forEach { closeGroup($0) } }
        for index in 0..<max(1, used.count) {
            try spend()
            var group = VectorNode()
            group.group = true
            if index == 0 {
                group.transform = addTransform(place)
                group.opacity = opacity
            }
            if index < used.count { group.clip = used[index] }
            groups.append(c.nodes.count)
            c.nodes.append(group)
        }
        let start = c.nodes.count
        filteredElement = e
        try element(e, isRoot: isRoot, style: style, pending: .identity)
        filteredElement = nil
        for filter in filters where c.nodes.count > start { try apply(filter, from: start, at: place) }
    }

    private mutating func apply(_ filter: SVGFilter, from start: Int, at place: CGAffineTransform) throws {
        let effect = filter.effect
        if !effect.drawsSource, effect.shadows.isEmpty {
            c.nodes.removeSubrange(start...)
            return
        }
        let box = try contentBox(from: start)
        var region: CGRect?
        if !filter.chain.isEmpty {
            guard let found = filterRegion(filter.chain, box.outline) else {
                c.nodes.removeSubrange(start...)
                return
            }
            region = found
        }
        let hasEffect = effect.blur > 0 || !effect.shadows.isEmpty
        var clip: Int32 = -1
        if let region, hasEffect, !region.contains(box.painted) {
            clip = try rectangleClip(region)
            var inner = VectorNode()
            inner.clip = clip
            try insert(inner, at: start)
        }
        if hasEffect {
            let index = c.effects.firstIndex(of: effect) ?? c.effects.count
            if index == c.effects.count { c.effects.append(effect) }
            var group = VectorNode()
            group.effect = Int32(index)
            try insert(group, at: start)
        }
        let reach = CGFloat(max(effect.blur, effect.shadows.map { $0.isInner ? 0 : max(abs($0.dx), abs($0.dy)) + 2 * $0.blur }.max() ?? 0)) + CGFloat(effect.blur)
        if hasEffect { warnAboutLargeArea(effect, box.painted.insetBy(dx: -reach, dy: -reach), region, at: place) }
        guard let region else { return }
        guard !region.contains(box.painted.insetBy(dx: -reach, dy: -reach)) else { return }
        var clipped = VectorNode()
        clipped.clip = clip >= 0 ? clip : try rectangleClip(region)
        try insert(clipped, at: start)
    }

    private mutating func warnAboutLargeArea(_ effect: VectorEffect, _ painted: CGRect, _ region: CGRect?, at place: CGAffineTransform) {
        let area = region.map { painted.intersection($0) } ?? painted
        guard !area.isNull else { return }
        let size = Double(c.width * c.height), box = Double(c.viewBox[2] * c.viewBox[3])
        let fit = size > 0 && box > 0 ? size / box : 1
        let pixels = Double(area.width * area.height) * abs(Double(place.a * place.d - place.b * place.c)) * fit
        let largest = VectorEffectBudget.largestArea(of: effect)
        if pixels > Double(largest) {
            warn("an effect on more than \(largest) pixels at the size of the drawing is drawn without the effect")
        }
    }

    private mutating func insert(_ group: VectorNode, at start: Int) throws {
        try spend()
        for index in start..<c.nodes.count { c.nodes[index].end += 1 }
        var group = group
        group.group = true
        group.end = Int32(c.nodes.count + 1)
        c.nodes.insert(group, at: start)
    }

    private func filterRegion(_ chain: [XMLElement], _ box: CGRect) -> CGRect? {
        let isBoxed = chain.compactMap { $0.attrs["filterUnits"] }.first != "userSpaceOnUse"
        func side(_ name: SVGName, _ fallback: String, _ axis: Int, _ whole: CGFloat) -> CGFloat? {
            let raw = chain.compactMap { $0.attrs[name] }.first ?? fallback
            return isBoxed ? SVGBuilder.boxFraction(raw).map { CGFloat($0) * whole } : length(raw, axis: axis).map { CGFloat($0) }
        }
        guard let x = side(.x, "-10%", 0, box.width), let y = side(.y, "-10%", 1, box.height),
              let width = side(.width, "120%", 0, box.width), let height = side(.height, "120%", 1, box.height), width > 0, height > 0 else { return nil }
        return CGRect(x: x + (isBoxed ? box.minX : 0), y: y + (isBoxed ? box.minY : 0), width: width, height: height)
    }
}
