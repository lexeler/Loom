#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry
import LoomNavigation

struct LoomLayerCanvas {
    typealias Pixel = SIMD4<Float>

    let left: Int
    let top: Int
    let width: Int
    let height: Int
    private(set) var pixels: [SIMD4<UInt8>]
    var isForCapture = false

    private static let largestSide: CGFloat = 8192
    private static let largestArea = 16 << 20
    private static let largestLayer: CGFloat = 65_536

    static func scale(_ scale: CGFloat, fitting size: CGSize) -> CGFloat? {
        let side = max(size.width, size.height), area = size.width * size.height
        guard scale > 0, side.isFinite, area.isFinite, side > 0, side <= largestLayer else { return nil }
        let bySide = (largestSide - 2) / side
        let byArea = area > 0 ? (CGFloat(largestArea) / area).squareRoot() * 0.99 : bySide
        return min(scale, bySide, byArea)
    }

    init?(covering device: CGRect) {
        guard !device.isNull, device.minX.isFinite, device.minY.isFinite, device.maxX.isFinite, device.maxY.isFinite else { return nil }
        let box = device.integral
        guard box.width >= 1, box.height >= 1, box.width <= Self.largestSide, box.height <= Self.largestSide,
              abs(box.minX) < 1e9, abs(box.minY) < 1e9, Int(box.width) * Int(box.height) <= Self.largestArea else { return nil }
        (left, top, width, height) = (Int(box.minX), Int(box.minY), Int(box.width), Int(box.height))
        pixels = [SIMD4<UInt8>](repeating: .zero, count: width * height)
    }

    var frame: CGRect { CGRect(x: left, y: top, width: width, height: height) }

    func empty() -> LoomLayerCanvas {
        var copy = self
        copy.pixels = [SIMD4<UInt8>](repeating: .zero, count: width * height)
        return copy
    }

    func covered(_ device: CGRect) -> (columns: Range<Int>, rows: Range<Int>) {
        let shared = device.intersection(frame)
        guard !shared.isNull, shared.width > 0, shared.height > 0 else { return (0 ..< 0, 0 ..< 0) }
        let box = shared.integral
        return ((Int(box.minX) - left ..< Int(box.maxX) - left).clamped(to: 0 ..< width), (Int(box.minY) - top ..< Int(box.maxY) - top).clamped(to: 0 ..< height))
    }

    var isClear: Bool { pixels.allSatisfy { $0 == .zero } }

    mutating func replace(_ device: CGRect, with other: LoomLayerCanvas) {
        let area = covered(device.intersection(other.frame))
        for row in area.rows {
            let from = (row + top - other.top) * other.width + area.columns.lowerBound + left - other.left
            pixels.replaceSubrange(row * width + area.columns.lowerBound ..< row * width + area.columns.upperBound, with: other.pixels[from ..< from + area.columns.count])
        }
    }

    func color(_ index: Int) -> Pixel { LoomPixelGrid.color(pixels[index]) }

    private mutating func put(_ color: Pixel, at index: Int) { pixels[index] = LoomPixelGrid.levels(color * 255) }

    @inline(__always)
    mutating func blend(_ source: Pixel, at index: Int) {
        guard source.w > 0 else { return }
        put(source + color(index) * (1 - source.w), at: index)
    }

    mutating func composite(_ other: LoomLayerCanvas, opacity: Float) {
        for index in pixels.indices where other.pixels[index].w > 0 {
            if opacity == 1, other.pixels[index].w == 255 || pixels[index] == .zero {
                pixels[index] = other.pixels[index]
            } else {
                blend(other.color(index) * opacity, at: index)
            }
        }
    }

    @inline(__always)
    mutating func multiply(_ coverage: (Int, Int) -> Float) {
        for row in 0 ..< height {
            for column in 0 ..< width where pixels[row * width + column].w > 0 {
                let part = coverage(column, row)
                if part < 1 { put(color(row * width + column) * part, at: row * width + column) }
            }
        }
    }

    mutating func cross(from old: LoomLayerCanvas, part: Float) {
        for index in pixels.indices { put(old.color(index) * (1 - part) + color(index) * part, at: index) }
    }

    func image() -> LoomPixelImage? {
        var bytes = [UInt8](repeating: 0, count: pixels.count * 4)
        for index in pixels.indices { bytes[pixel: index * 4] = pixels[index] }
        return LoomBitmap.image(bytes, width: width, height: height, bytesPerRow: width * 4, space: LoomRasterSpace.sRGB)
    }
}

enum LoomLayerRaster {
    typealias Pixel = LoomLayerCanvas.Pixel

    private static let deepest = 32
    private static let samples = 8

    static func channels(_ color: LoomColor) -> (red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        let parts = color.components ?? []
        if parts.count >= 4 { return (parts[0], parts[1], parts[2], parts[3]) }
        if parts.count == 2 { return (parts[0], parts[0], parts[0], parts[1]) }
        return (0, 0, 0, 0)
    }

    static func premultiplied(_ color: LoomColor?) -> Pixel {
        guard let color else { return .zero }
        let parts = channels(color), alpha = Float(parts.alpha)
        return Pixel(Float(parts.blue) * alpha, Float(parts.green) * alpha, Float(parts.red) * alpha, alpha)
    }

    static func apply(_ transform: LoomTransform, _ point: CGPoint) -> CGPoint {
        CGPoint(x: transform.a * point.x + transform.c * point.y + transform.tx, y: transform.b * point.x + transform.d * point.y + transform.ty)
    }

    static func box(_ rect: CGRect, _ transform: LoomTransform) -> CGRect {
        rect.isNull ? .null : LoomRect(rect).applying(transform).cgRect
    }

    static func pixelsPerUnit(_ transform: LoomTransform) -> CGFloat {
        abs(transform.a * transform.d - transform.b * transform.c).squareRoot()
    }

    static func placement(_ layer: SimpleLayer) -> LoomTransform {
        let frame = layer.runFrame
        let anchor = CGPoint(x: frame.width * layer.anchorPoint.x, y: frame.height * layer.anchorPoint.y)
        var result = LoomTransform(translationX: -anchor.x, y: -anchor.y).concatenating(layer.placedTransform)
            .concatenating(LoomTransform(translationX: frame.minX + anchor.x, y: frame.minY + anchor.y))
        let resting = layer.transformedFrame(around: layer.anchorPoint), shown = layer.shownFrame
        if resting != shown, resting.width > 0, resting.height > 0 {
            result = result.concatenating(LoomTransform(translationX: -resting.midX, y: -resting.midY))
                .concatenating(LoomTransform(scaleX: shown.width / resting.width, y: shown.height / resting.height))
                .concatenating(LoomTransform(translationX: shown.midX, y: shown.midY))
        }
        return result
    }

    private static func ownBounds(_ layer: SimpleLayer) -> CGRect { CGRect(origin: .zero, size: layer.runFrame.size) }

    static func extent(_ layer: SimpleLayer, depth: Int = 0) -> CGRect {
        guard depth < deepest, !layer.isHidden else { return .null }
        let bounds = ownBounds(layer)
        var result = CGRect.null
        if layer.shownBackground != nil || layer.shownBorderWidth > 0 || layer is LoomGradientLayer { result = bounds }
        if let look = (layer as? LoomShapeLayer)?.look {
            let grown = reach(width: look.stroke == nil ? 0 : look.lineWidth, join: look.join, miterLimit: look.miterLimit)
            let scrolled = layer.playedScroll ?? .zero
            result = result.union(look.path.boundingBoxOfPath.insetBy(dx: -grown, dy: -grown).offsetBy(dx: scrolled.x, dy: scrolled.y))
        }
        if let frame = layer.pictureFrame { result = result.union(frame) }
        if let host = (layer as? LoomLayerHostRootLayer)?.host { result = result.union(CGRect(origin: layer.playedScroll ?? .zero, size: host.view.frame.size)) }
        for child in layer.sublayers ?? [] { result = result.union(box(extent(child, depth: depth + 1), placement(child))) }
        if layer.masksToBounds { result = result.intersection(bounds) }
        if let fade = layer.runs?.pose.transition { result = result.union(fade.frame) }
        if let mask = layer.mask { result = result.intersection(box(extent(mask, depth: depth + 1), placement(mask))) }
        return result
    }

    private static func reach(width: CGFloat, join: LoomStrokeJoin, miterLimit: CGFloat) -> CGFloat {
        let widest = join == .miter ? miterLimit : 1.5
        return width / 2 * max(1, widest)
    }

    static func area(_ layer: SimpleLayer, scale: CGFloat, visible: CGRect) -> CGRect {
        let whole = box(extent(layer), placement(layer))
        guard !whole.isNull, whole.intersects(visible) else { return .null }
        let near = whole.width <= visible.width * 2 && whole.height <= visible.height * 2
        let fits = LoomLayerCanvas.scale(scale, fitting: whole.size) == scale
        return near && fits ? whole : whole.intersection(visible)
    }

    static func flattened(_ layer: SimpleLayer, area: CGRect, scale: CGFloat, forCapture: Bool = false) -> (image: LoomPixelImage, frame: CGRect)? {
        guard !area.isNull, let used = LoomLayerCanvas.scale(scale, fitting: area.size) else { return nil }
        let device = LoomTransform(scaleX: used, y: used)
        guard var canvas = LoomLayerCanvas(covering: box(area, device)) else { return nil }
        canvas.isForCapture = forCapture
        render(layer, into: &canvas, placement(layer).concatenating(device), opacity: 1, depth: 0)
        if forCapture, canvas.isClear { return nil }
        return picture(canvas, scale: used)
    }

    private static func picture(_ canvas: LoomLayerCanvas, scale: CGFloat) -> (image: LoomPixelImage, frame: CGRect)? {
        let frame = canvas.frame
        return canvas.image().map { ($0, CGRect(x: frame.minX / scale, y: frame.minY / scale, width: frame.width / scale, height: frame.height / scale)) }
    }

    static func composed(_ hosted: [(layer: SimpleLayer, frame: CGRect, scale: CGSize, opacity: Float)], over document: LoomPixelImage, scale: CGFloat) -> LoomPixelImage? {
        let bounds = CGRect(x: 0, y: 0, width: document.width, height: document.height)
        guard var canvas = LoomLayerCanvas(covering: bounds) else { return nil }
        draw(document, in: bounds, into: &canvas, .identity, nearest: true, tint: nil, clip: nil)
        let device = LoomTransform(scaleX: scale, y: scale)
        for item in hosted {
            let shift = LoomTransform(scaleX: item.scale.width, y: item.scale.height).concatenating(LoomTransform(translationX: item.frame.minX, y: item.frame.minY))
            let place = placement(item.layer).concatenating(shift).concatenating(device)
            render(item.layer, into: &canvas, place, opacity: item.opacity, depth: 0)
        }
        return canvas.image()
    }

    static func snapshot(_ layer: SimpleLayer) -> LoomLayerStill? {
        let area = extent(layer)
        guard !area.isNull, let scale = LoomLayerCanvas.scale(max(1, SimpleLayer.screenScale), fitting: area.size) else { return nil }
        let device = LoomTransform(scaleX: scale, y: scale)
        guard var canvas = LoomLayerCanvas(covering: box(area, device)) else { return nil }
        content(layer, into: &canvas, device, depth: 0)
        return picture(canvas, scale: scale).map { LoomLayerStill(image: $0.image, frame: $0.frame) }
    }

    private static func render(_ layer: SimpleLayer, into canvas: inout LoomLayerCanvas, _ transform: LoomTransform, opacity: Float, depth: Int) {
        let alpha = opacity * Float(max(0, min(1, layer.shownOpacity)))
        guard depth < deepest, !layer.isHidden, alpha > 0, !canvas.isForCapture || !layer.isHeldFromCapture else { return }
        let fade = canvas.isForCapture ? nil : layer.runs?.pose.transition
        let fadesAsOne = alpha < 1 && layer.sublayers?.isEmpty == false
        guard layer.mask != nil || fade != nil || fadesAsOne else {
            if alpha == 1 { return content(layer, into: &canvas, transform, depth: depth) }
            var group = canvas.empty()
            content(layer, into: &group, transform, depth: depth)
            return canvas.composite(group, opacity: alpha)
        }
        var group = canvas.empty()
        content(layer, into: &group, transform, depth: depth)
        if let fade {
            var old = canvas.empty()
            if let image = fade.image { draw(image, in: fade.frame, into: &old, transform, nearest: false, tint: nil, clip: nil) }
            group.cross(from: old, part: Float(max(0, min(1, fade.part))))
        }
        if let mask = layer.mask {
            var stencil = canvas.empty()
            render(mask, into: &stencil, placement(mask).concatenating(transform), opacity: 1, depth: depth + 1)
            let width = stencil.width
            group.multiply { column, row in Float(stencil.pixels[row * width + column].w) / 255 }
        }
        canvas.composite(group, opacity: alpha)
    }

    private static func content(_ layer: SimpleLayer, into canvas: inout LoomLayerCanvas, _ transform: LoomTransform, depth: Int) {
        let bounds = ownBounds(layer), radius = layer.shownCornerRadius
        let round = Round(bounds, radius: radius, corners: layer.maskedCorners, transform)
        if let fill = layer.shownBackground {
            let color = premultiplied(fill)
            paint(&canvas, bounds, transform) { _, point in color * round.coverage(point) }
        }
        if let gradient = layer as? LoomGradientLayer {
            draw(gradient.look, round: round, into: &canvas, transform)
        } else if let shape = layer as? LoomShapeLayer {
            if let look = shape.look { draw(look, into: &canvas, layer.playedScroll.map { LoomTransform(translationX: $0.x, y: $0.y).concatenating(transform) } ?? transform) }
        } else if let host = (layer as? LoomLayerHostRootLayer)?.host {
            let scale = max(1, pixelsPerUnit(transform))
            if let image = canvas.isForCapture ? host.view.capture(scale: scale) : host.view.snapshotImage(scale: scale) {
                draw(image, in: CGRect(origin: layer.playedScroll ?? .zero, size: host.view.frame.size), into: &canvas, transform, nearest: false, tint: nil, clip: nil)
            }
        } else if let picture = layer.picture, let frame = layer.pictureFrame {
            let filter = layer.filter(for: picture, across: frame.width * hypot(transform.a, transform.b))
            draw(picture, in: frame, into: &canvas, transform, nearest: filter == .nearest, tint: layer.contentsTint, clip: layer.masksToBounds || radius > 0 ? round : nil)
        }
        if let children = layer.sublayers, !children.isEmpty {
            if layer.masksToBounds {
                var group = canvas.empty()
                for child in layer.paintedSublayers { render(child, into: &group, placement(child).concatenating(transform), opacity: 1, depth: depth + 1) }
                let inverse = transform.inverted(), left = group.left, top = group.top
                group.multiply { column, row in round.coverage(apply(inverse, CGPoint(x: CGFloat(left + column) + 0.5, y: CGFloat(top + row) + 0.5))).x }
                canvas.composite(group, opacity: 1)
            } else {
                for child in layer.paintedSublayers { render(child, into: &canvas, placement(child).concatenating(transform), opacity: 1, depth: depth + 1) }
            }
        }
        let width = layer.shownBorderWidth
        if width > 0, let color = layer.shownBorderColor {
            let ink = premultiplied(color)
            let inner = Round(bounds.insetBy(dx: width, dy: width), radius: max(0, radius - width), corners: layer.maskedCorners, transform)
            paint(&canvas, bounds, transform) { _, point in ink * (round.coverage(point) * (1 - inner.coverage(point).x)) }
        }
    }

    struct Round {
        private let rect: CGRect
        private let radius: CGFloat
        private let corners: CACornerMask
        private let unit: CGFloat

        init(_ rect: CGRect, radius: CGFloat, corners: CACornerMask = .all, _ transform: LoomTransform) {
            (self.rect, self.corners) = (rect, corners)
            self.radius = max(0, min(radius, min(rect.width, rect.height) / 2))
            unit = LoomLayerRaster.pixelsPerUnit(transform)
        }

        @inline(__always)
        func coverage(_ point: CGPoint) -> Pixel {
            guard rect.width > 0, rect.height > 0 else { return .zero }
            let corner: CACornerMask = point.y < rect.midY ? (point.x < rect.midX ? .layerMinXMinYCorner : .layerMaxXMinYCorner)
                : (point.x < rect.midX ? .layerMinXMaxYCorner : .layerMaxXMaxYCorner)
            let radius = corners.contains(corner) ? radius : 0
            let across = abs(point.x - rect.midX) - (rect.width / 2 - radius)
            let down = abs(point.y - rect.midY) - (rect.height / 2 - radius)
            let farther = max(across, down), outside = min(across, down) > 0 ? hypot(across, down) : max(farther, 0)
            let distance = outside + min(farther, 0) - radius
            return Pixel(repeating: Float(max(0, min(1, 0.5 - distance * unit))))
        }
    }

    @inline(__always)
    private static func paint(_ canvas: inout LoomLayerCanvas, _ rect: CGRect, _ transform: LoomTransform, _ color: (Int, CGPoint) -> Pixel) {
        guard rect.width > 0, rect.height > 0, pixelsPerUnit(transform) > 0 else { return }
        let inverse = transform.inverted(), area = canvas.covered(box(rect, transform))
        for row in area.rows {
            for column in area.columns {
                let index = row * canvas.width + column
                let point = apply(inverse, CGPoint(x: CGFloat(canvas.left + column) + 0.5, y: CGFloat(canvas.top + row) + 0.5))
                canvas.blend(color(index, point), at: index)
            }
        }
    }

    static func draw(_ picture: LoomPixelImage, in frame: CGRect, into canvas: inout LoomLayerCanvas, _ transform: LoomTransform, nearest: Bool, tint: LoomColor?, clip: Round?) {
        guard frame.width > 0, frame.height > 0, let grid = LoomPixelGrid(picture) else { return }
        let across = CGFloat(grid.width) / frame.width, down = CGFloat(grid.height) / frame.height
        let inside = Round(frame, radius: 0, transform), ink = tint.map { premultiplied($0) }
        paint(&canvas, frame, transform) { _, point in
            var covered = inside.coverage(point).x
            if let clip { covered *= clip.coverage(point).x }
            guard covered > 0 else { return .zero }
            let x = (point.x - frame.minX) * across, y = (point.y - frame.minY) * down
            let color: Pixel = nearest ? grid.pixel(Int(max(0, min(x, CGFloat(grid.width)))), Int(max(0, min(y, CGFloat(grid.height))))) : grid.smooth(x, y)
            return (ink.map { $0 * color.w } ?? color) * covered
        }
    }

    private static func draw(_ look: LoomGradientLayer.Look, round: Round, into canvas: inout LoomLayerCanvas, _ transform: LoomTransform) {
        guard look.size.width > 0, look.size.height > 0 else { return }
        let table = ramp(look.colors, look.locations)
        guard let last = table.indices.last else { return }
        let start = look.start, along = CGPoint(x: look.end.x - start.x, y: look.end.y - start.y)
        let length = along.x * along.x + along.y * along.y
        let turn = atan2(along.y, along.x)
        paint(&canvas, CGRect(origin: .zero, size: look.size), transform) { _, point in
            let x = point.x / look.size.width - start.x, y = point.y / look.size.height - start.y
            let part: CGFloat
            switch look.type {
            case .axial:
                let projection = x * along.x + y * along.y
                part = length > 0 ? projection / length : 0
            case .radial:
                let spreads = along.x != 0 && along.y != 0
                part = spreads ? hypot(x / along.x, y / along.y) : 1
            case .conic:
                let angle = (atan2(y, x) - turn) / (2 * .pi)
                part = angle - angle.rounded(.down)
            }
            let index = Int((max(0, min(1, part)) * CGFloat(last)).rounded())
            return table[index] * round.coverage(point)
        }
    }

    private static func ramp(_ colors: [LoomColor], _ locations: [Double]?) -> [Pixel] {
        let stops: [Pixel] = colors.map { color in
            let parts = channels(color)
            return Pixel(Float(parts.blue), Float(parts.green), Float(parts.red), Float(parts.alpha))
        }
        guard let first = stops.first, let final = stops.last else { return [] }
        let even = (0 ..< stops.count).map { Double($0) / Double(max(1, stops.count - 1)) }
        let places = locations.flatMap { $0.count == stops.count ? $0 : nil } ?? even
        var segment = 0
        return (0 ..< 1024).map { step in
            let at = Double(step) / 1023
            while segment + 1 < places.count, at >= places[segment + 1] { segment += 1 }
            var color = at < places[0] ? first : final
            if at >= places[0], segment + 1 < stops.count {
                let span = places[segment + 1] - places[segment]
                let part = Float(span > 0 ? (at - places[segment]) / span : 1)
                color = stops[segment] * (1 - part) + stops[segment + 1] * part
            }
            return Pixel(color.x * color.w, color.y * color.w, color.z * color.w, color.w)
        }
    }

    static func gradient(_ look: LoomGradientLayer.Look) -> LoomPixelImage? {
        guard let scale = LoomLayerCanvas.scale(look.scale, fitting: look.size) else { return nil }
        let device = LoomTransform(scaleX: scale, y: scale), bounds = CGRect(origin: .zero, size: look.size)
        guard var canvas = LoomLayerCanvas(covering: box(bounds, device)) else { return nil }
        draw(look, round: Round(bounds, radius: look.radius, corners: look.corners, device), into: &canvas, device)
        return canvas.image()
    }

    static func shape(_ look: LoomShapeLayer.Look) -> (image: LoomPixelImage, frame: CGRect)? {
        let width = look.stroke == nil ? 0 : look.lineWidth
        let grown = reach(width: width, join: look.join, miterLimit: look.miterLimit)
        let area = look.path.boundingBoxOfPath.insetBy(dx: -grown, dy: -grown)
        guard !area.isNull, let scale = LoomLayerCanvas.scale(look.scale, fitting: area.size) else { return nil }
        let device = LoomTransform(scaleX: scale, y: scale)
        guard var canvas = LoomLayerCanvas(covering: box(area, device)) else { return nil }
        draw(look, into: &canvas, device)
        return picture(canvas, scale: scale)
    }

    private static func draw(_ look: LoomShapeLayer.Look, into canvas: inout LoomLayerCanvas, _ transform: LoomTransform) {
        let unit = pixelsPerUnit(transform)
        guard unit > 0, unit.isFinite else { return }
        let lines = polylines(look.path, unit: unit)
        if let fill = look.fill {
            let polygons = lines.map { line in line.points.map { apply(transform, $0) } }
            paint(&canvas, polygons, evenOdd: look.rule == .evenOdd, premultiplied(fill))
        }
        if let stroke = look.stroke, look.lineWidth > 0 {
            let kept = trimmed(lines, from: look.strokeStart, to: look.strokeEnd)
            let polygons = outline(kept, look, unit: unit).map { polygon in oriented(polygon.map { apply(transform, $0) }) }
            paint(&canvas, polygons, evenOdd: false, premultiplied(stroke))
        }
    }

    struct Line {
        var points: [CGPoint]
        var closed = false
    }

    private static func span(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }

    static func polylines(_ path: LoomShapePath, unit: CGFloat) -> [Line] {
        var lines: [Line] = [], current = Line(points: [])
        func finish() {
            if current.points.count > 1 { lines.append(current) }
            current = Line(points: [])
        }
        for element in path.elements {
            switch element {
            case let .move(point):
                finish()
                current.points = [point]
            case let .line(point):
                current.points.append(point)
            case let .curve(first, second, end):
                guard let start = current.points.last else { continue }
                let bend = span(start, first) + span(first, second) + span(second, end)
                let steps = bend.isFinite ? Int(max(4, min(96, (bend * unit).squareRoot() * 2))) : 4
                for step in 1 ... steps {
                    let t = CGFloat(step) / CGFloat(steps), u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                    let near = CGPoint(x: a * start.x + b * first.x, y: a * start.y + b * first.y)
                    let far = CGPoint(x: c * second.x + d * end.x, y: c * second.y + d * end.y)
                    current.points.append(CGPoint(x: near.x + far.x, y: near.y + far.y))
                }
            case .close:
                guard let start = current.points.first else { continue }
                current.closed = true
                finish()
                current.points = [start]
            }
        }
        finish()
        return lines
    }

    private static func trimmed(_ lines: [Line], from: CGFloat, to: CGFloat) -> [Line] {
        let low = max(0, min(1, from)), high = max(0, min(1, to))
        if low <= 0, high >= 1 { return lines }
        guard high > low else { return [] }
        let walks = lines.map { line in line.closed ? line.points + [line.points[0]] : line.points }
        let total = walks.reduce(CGFloat(0)) { sum, walk in zip(walk, walk.dropFirst()).reduce(sum) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }
        let begin = low * total, end = high * total
        var result: [Line] = [], travelled: CGFloat = 0
        for walk in walks {
            var kept: [CGPoint] = []
            for (a, b) in zip(walk, walk.dropFirst()) {
                let length = hypot(b.x - a.x, b.y - a.y)
                defer { travelled += length }
                let first = max(0, begin - travelled), last = min(length, end - travelled)
                guard length > 0, last > first else { continue }
                func point(_ at: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * at / length, y: a.y + (b.y - a.y) * at / length) }
                if kept.isEmpty { kept.append(point(first)) }
                kept.append(point(last))
            }
            if kept.count > 1 { result.append(Line(points: kept)) }
        }
        return result
    }

    private static func disk(_ center: CGPoint, _ radius: CGFloat, unit: CGFloat) -> [CGPoint] {
        let steps = Int(max(8, min(64, radius * unit * 3)))
        return (0 ..< steps).map { step in
            let angle = CGFloat(step) / CGFloat(steps) * 2 * .pi
            return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        }
    }

    static func outline(_ lines: [Line], _ look: LoomShapeLayer.Look, unit: CGFloat) -> [[CGPoint]] {
        let half = look.lineWidth / 2
        var result: [[CGPoint]] = []
        func plus(_ a: CGPoint, _ b: CGPoint, _ k: CGFloat = 1) -> CGPoint { CGPoint(x: a.x + b.x * k, y: a.y + b.y * k) }
        for line in lines {
            var points: [CGPoint] = []
            for point in line.points where points.last != point { points.append(point) }
            if line.closed, points.count > 1, points.last == points.first { points.removeLast() }
            guard points.count > 1 else {
                if look.cap == .round, let only = points.first { result.append(disk(only, half, unit: unit)) }
                continue
            }
            let walk = line.closed ? points + [points[0]] : points
            let ways: [CGPoint] = zip(walk, walk.dropFirst()).map { a, b in
                let length = hypot(b.x - a.x, b.y - a.y)
                return CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length)
            }
            let sides: [CGPoint] = ways.map { CGPoint(x: -$0.y * half, y: $0.x * half) }
            for (index, side) in sides.enumerated() {
                let a = walk[index], b = walk[index + 1]
                result.append([plus(a, side), plus(b, side), plus(b, side, -1), plus(a, side, -1)])
            }
            let joints = line.closed ? Array(0 ..< sides.count) : Array(1 ..< sides.count)
            for joint in joints {
                let before = (joint + sides.count - 1) % sides.count, at = walk[joint]
                if look.join == .round {
                    result.append(disk(at, half, unit: unit))
                    continue
                }
                let cross = ways[before].x * ways[joint].y - ways[before].y * ways[joint].x
                for sign in [CGFloat(1), -1] {
                    let a = plus(at, sides[before], sign), b = plus(at, sides[joint], sign)
                    var corner = [at, a, b]
                    if look.join == .miter, abs(cross) > 1e-6 {
                        let reach = ((b.x - a.x) * ways[joint].y - (b.y - a.y) * ways[joint].x) / cross
                        let tip = plus(a, ways[before], reach)
                        if reach > 0, hypot(tip.x - at.x, tip.y - at.y) <= half * look.miterLimit { corner = [at, a, tip, b] }
                    }
                    result.append(corner)
                }
            }
            guard !line.closed, let start = ways.first, let end = ways.last, let first = sides.first, let final = sides.last else { continue }
            let head = points[0], tail = points[points.count - 1]
            if look.cap == .round {
                result.append(disk(head, half, unit: unit))
                result.append(disk(tail, half, unit: unit))
            } else if look.cap == .square {
                let back = plus(head, start, -half), ahead = plus(tail, end, half)
                result.append([plus(back, first), plus(head, first), plus(head, first, -1), plus(back, first, -1)])
                result.append([plus(tail, final), plus(ahead, final), plus(ahead, final, -1), plus(tail, final, -1)])
            }
        }
        return result
    }

    static func oriented(_ polygon: [CGPoint]) -> [CGPoint] {
        var area: CGFloat = 0
        for (a, b) in zip(polygon, polygon.dropFirst() + polygon.prefix(1)) { area += a.x * b.y - b.x * a.y }
        return area < 0 ? polygon.reversed() : polygon
    }

    private struct Edge {
        let top: CGFloat
        let bottom: CGFloat
        let x: CGFloat
        let slope: CGFloat
        let way: Int
    }

    static func paint(_ canvas: inout LoomLayerCanvas, _ polygons: [[CGPoint]], evenOdd: Bool, _ color: Pixel) {
        guard color.w > 0 else { return }
        var edges: [Edge] = []
        for polygon in polygons {
            for (first, second) in zip(polygon, polygon.dropFirst() + polygon.prefix(1)) {
                guard first.y != second.y, first.x.isFinite, first.y.isFinite, second.x.isFinite, second.y.isFinite else { continue }
                let down = first.y < second.y, a = down ? first : second, b = down ? second : first
                edges.append(Edge(top: a.y - CGFloat(canvas.top), bottom: b.y - CGFloat(canvas.top), x: a.x - CGFloat(canvas.left), slope: (b.x - a.x) / (b.y - a.y), way: down ? 1 : -1))
            }
        }
        edges.sort { $0.top < $1.top }
        guard let first = edges.first else { return }
        let share = 1 / Float(samples)
        var next = 0, active: [Edge] = [], crossings: [(x: CGFloat, way: Int)] = [], line = [Float](repeating: 0, count: canvas.width)
        let start = Int(max(0, min(CGFloat(canvas.height), first.top)))
        for row in start ..< canvas.height {
            active.removeAll { $0.bottom <= CGFloat(row) }
            while next < edges.count, edges[next].top < CGFloat(row + 1) {
                if edges[next].bottom > CGFloat(row) { active.append(edges[next]) }
                next += 1
            }
            if active.isEmpty {
                if next == edges.count { break }
                continue
            }
            var low = canvas.width, high = 0
            for step in 0 ..< samples {
                let y = CGFloat(row) + (CGFloat(step) + 0.5) / CGFloat(samples)
                crossings.removeAll(keepingCapacity: true)
                for edge in active where edge.top <= y && y < edge.bottom { crossings.append((edge.x + (y - edge.top) * edge.slope, edge.way)) }
                crossings.sort { $0.x < $1.x }
                var winding = 0
                for index in crossings.indices.dropLast() {
                    winding += crossings[index].way
                    guard evenOdd ? winding & 1 != 0 : winding != 0 else { continue }
                    let from = max(0, crossings[index].x), to = min(CGFloat(canvas.width), crossings[index + 1].x)
                    guard to > from else { continue }
                    let head = Int(from), tail = min(canvas.width - 1, Int(to))
                    for column in head ... tail {
                        let part = column > head && column < tail ? 1 : min(to, CGFloat(column + 1)) - max(from, CGFloat(column))
                        if part > 0 { line[column] += Float(part) * share }
                    }
                    low = min(low, head)
                    high = max(high, tail + 1)
                }
            }
            guard low < high else { continue }
            for column in low ..< high where line[column] > 0 {
                canvas.blend(color * min(1, line[column]), at: row * canvas.width + column)
                line[column] = 0
            }
        }
    }

    static func border(_ look: LoomBorderLook) -> LoomPixelImage? {
        guard let scale = LoomLayerCanvas.scale(look.scale, fitting: look.size) else { return nil }
        let device = LoomTransform(scaleX: scale, y: scale), bounds = CGRect(origin: .zero, size: look.size)
        guard var canvas = LoomLayerCanvas(covering: box(bounds, device)) else { return nil }
        let ink = premultiplied(look.color), outer = Round(bounds, radius: look.radius, corners: look.corners, device)
        let inner = Round(bounds.insetBy(dx: look.width, dy: look.width), radius: max(0, look.radius - look.width), corners: look.corners, device)
        let edge = max(look.radius, look.width) + 1 / scale, hollow = bounds.insetBy(dx: edge, dy: edge)
        paint(&canvas, bounds, device) { _, point in hollow.contains(point) ? .zero : ink * (outer.coverage(point) * (1 - inner.coverage(point).x)) }
        return canvas.image()
    }

    static func holdsDocument(_ layer: SimpleLayer, depth: Int = 0) -> Bool {
        guard depth < deepest else { return false }
        if (layer as? LoomLayerHostRootLayer)?.host != nil { return true }
        if let mask = layer.mask, holdsDocument(mask, depth: depth + 1) { return true }
        return layer.sublayers?.contains { holdsDocument($0, depth: depth + 1) } == true
    }

    static func magnified(_ picture: LoomPixelImage, size: CGSize, scale: CGFloat) -> LoomPixelImage? {
        guard size.width * scale != CGFloat(picture.width), let used = LoomLayerCanvas.scale(scale, fitting: size) else { return nil }
        let device = LoomTransform(scaleX: used, y: used), bounds = CGRect(origin: .zero, size: size)
        guard var canvas = LoomLayerCanvas(covering: box(bounds, device)) else { return nil }
        draw(picture, in: bounds, into: &canvas, device, nearest: true, tint: nil, clip: nil)
        return canvas.image()
    }
}

public extension SimpleLayer {
    var needsFlattening: Bool { runs?.pose.transition != nil || (mask != nil && stencil == nil && maskCorners == nil && !isOpenSlot) }
    private var isOpenSlot: Bool { slotFade.map { $0.shownFade == nil } == true }

    var paintedBorder: (image: LoomPixelImage, frame: CGRect)? {
        let width = shownBorderWidth
        guard width > 0, let color = shownBorderColor else {
            ring = nil
            return nil
        }
        let look = LoomBorderLook(size: runFrame.size, width: width, radius: shownCornerRadius, corners: maskedCorners, color: color, scale: Self.screenScale)
        if ring?.look != look { ring = LoomLayerRaster.border(look).map { (look, $0) } }
        return ring.map { ($0.image, CGRect(origin: .zero, size: look.size)) }
    }

    func flattened(scale: CGFloat, visible: CGRect) -> (image: LoomPixelImage, frame: CGRect)? {
        let area = LoomLayerRaster.area(self, scale: scale, visible: visible)
        guard !area.isNull else { return nil }
        let place = runFrame
        if let flat, flat.scale == scale, flat.area == area, flat.place == place { return flat.content }
        let content = LoomLayerRaster.flattened(self, area: area, scale: scale)
        flat = LoomLayerRaster.holdsDocument(self) ? nil : LoomFlatLayer(scale: scale, area: area, place: place, content: content)
        return content
    }
}

struct LoomBorderLook: Equatable {
    let size: CGSize
    let width: CGFloat
    let radius: CGFloat
    let corners: CACornerMask
    let color: LoomColor
    let scale: CGFloat
}

struct LoomFlatLayer {
    let scale: CGFloat
    let area: CGRect
    let place: CGRect
    let content: (image: LoomPixelImage, frame: CGRect)?
}
#endif
