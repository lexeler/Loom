#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry

public protocol LoomContextPictureBackend: LoomPictureBackend {
    func image(of text: LoomHostTextLayout, in frame: CGRect, scale: CGFloat) -> LoomPixelImage?
    func image(of ink: LoomInkScene, region: CGRect, scale: CGFloat) -> LoomPixelImage?
}

final class LoomContextTexts {
    private struct Key: Hashable {
        let label: LoomCoreTextBackend.Label
        let width: CGFloat
        let scale: CGFloat
    }

    typealias Picture = (image: LoomPixelImage, frame: CGRect)

    private static let margin: CGFloat = 2
    private static let kept = 512

    private var pictures: [Key: Picture] = [:]

    func picture(of label: LoomCoreTextBackend.Label, width: CGFloat, scale: CGFloat) -> Picture? {
        let key = Key(label: label, width: width, scale: scale)
        if let known = pictures[key] { return known }
        guard let picture = label.layout(width: width).flatMap({ Self.picture(of: $0, scale: scale) }) else { return nil }
        if pictures.count >= Self.kept { pictures = [:] }
        pictures[key] = picture
        return picture
    }

    static func picture(of layout: LoomHostTextLayout, scale: CGFloat) -> Picture? {
        guard let backend = LoomPictureBackends.current as? LoomContextPictureBackend, layout.size.width > 0 else { return nil }
        let margin = Self.margin
        let columns = ((layout.size.width + margin * 2) * scale).rounded(.up)
        let rows = ((layout.size.height + margin * 2) * scale).rounded(.up)
        let frame = CGRect(x: -margin, y: -margin, width: columns / scale, height: rows / scale)
        return backend.image(of: layout, in: frame, scale: scale).map { ($0, frame) }
    }
}

private extension LoomLayerCanvas {
    @inline(__always)
    mutating func blend(_ columns: Range<Int>, _ rows: Range<Int>, _ color: (_ index: Int, _ column: Int, _ row: Int) -> Pixel) {
        var index = 0
        for row in rows {
            let start = (row - top) * width - left
            for column in columns {
                blend(color(index, column, row), at: start + column)
                index += 1
            }
        }
    }
}

final class LoomContextInkRaster {
    private typealias Pixel = LoomLayerCanvas.Pixel

    struct State {
        var transform: LoomTransform
        var box: CGRect
        var cover: [Float]?
        var fill = LoomColor.black
        var stroke = LoomColor.black
        var width: CGFloat = 1
        var cap = LoomStrokeCap.butt
        var join = LoomStrokeJoin.miter
        var dash: [CGFloat] = []
    }

    private struct Cover {
        let box: CGRect
        var values: [Float]
    }

    private struct Clip {
        private let values: [Float]?
        private let width: Int
        private let start: Int

        init(_ state: State) {
            (values, width) = (state.cover, Int(state.box.width))
            start = Int(state.box.minY) * width + Int(state.box.minX)
        }

        @inline(__always)
        func callAsFunction(_ column: Int, _ row: Int) -> Float { values.map { $0[row * width + column - start] } ?? 1 }
    }

    private(set) var canvas: LoomLayerCanvas
    var state: State
    private var saved: [State] = []
    private let texts: LoomContextTexts

    init(canvas: LoomLayerCanvas, region: CGRect, scale: CGFloat, texts: LoomContextTexts) {
        self.canvas = canvas
        self.texts = texts
        state = State(transform: LoomTransform(scaleX: scale, y: scale), box: region.intersection(canvas.frame))
    }

    func save() { saved.append(state) }

    func restore() {
        if let last = saved.popLast() { state = last }
    }

    func concatenate(_ transform: LoomTransform) { state.transform = transform.concatenating(state.transform) }

    private var unit: CGFloat { LoomLayerRaster.pixelsPerUnit(state.transform) }

    private var isUpright: Bool { state.transform.b == 0 && state.transform.c == 0 }

    private func device(_ point: CGPoint) -> CGPoint { LoomLayerRaster.apply(state.transform, point) }

    private func pixels(_ area: CGRect) -> (columns: Range<Int>, rows: Range<Int>)? {
        guard !area.isNull, area.width >= 1, area.height >= 1 else { return nil }
        return (Int(area.minX) ..< Int(area.maxX), Int(area.minY) ..< Int(area.maxY))
    }

    private func path(_ shape: LoomContextCanvas.Shape) -> LoomShapePath {
        var path = LoomShapePath()
        switch shape {
        case let .rect(rect): path.add(rect: rect.standardized)
        case let .ellipse(rect): path.add(ellipseIn: rect.standardized)
        case let .path(given): path = given
        }
        return path
    }

    private func lines(_ shape: LoomContextCanvas.Shape) -> [LoomLayerRaster.Line] {
        LoomLayerRaster.polylines(path(shape), unit: unit)
    }

    private func cover(_ polygons: [[CGPoint]], evenOdd: Bool) -> Cover? {
        var bounds = CGRect.null
        for polygon in polygons {
            for point in polygon where point.x.isFinite && point.y.isFinite { bounds = bounds.union(CGRect(origin: point, size: .zero)) }
        }
        guard !bounds.isNull else { return nil }
        let area = bounds.integral.intersection(state.box)
        guard pixels(area) != nil, var scratch = LoomLayerCanvas(covering: area) else { return nil }
        LoomLayerRaster.paint(&scratch, polygons, evenOdd: evenOdd, Pixel(repeating: 1))
        return Cover(box: area, values: scratch.pixels.map { Float($0.w) / 255 })
    }

    private func cover(upright rect: CGRect) -> Cover? {
        let area = rect.integral.intersection(state.box)
        guard let (columns, rows) = pixels(area) else { return nil }
        let across = columns.map { max(0, min(rect.maxX, CGFloat($0 + 1)) - max(rect.minX, CGFloat($0))) }
        var values: [Float] = []
        values.reserveCapacity(columns.count * rows.count)
        for row in rows {
            let down = max(0, min(rect.maxY, CGFloat(row + 1)) - max(rect.minY, CGFloat(row)))
            for part in across { values.append(Float(part * down)) }
        }
        return Cover(box: area, values: values)
    }

    private func cover(_ shape: LoomContextCanvas.Shape) -> Cover? {
        if case let .rect(rect) = shape, isUpright { return cover(upright: LoomLayerRaster.box(rect.standardized, state.transform)) }
        return cover(lines(shape).map { line in line.points.map(device) }, evenOdd: false)
    }

    private func blend(_ color: LoomColor, over cover: Cover?) {
        guard let cover, let (columns, rows) = pixels(cover.box) else { return }
        let ink = LoomLayerRaster.premultiplied(color)
        guard ink.w > 0 else { return }
        let clip = Clip(state)
        canvas.blend(columns, rows) { index, column, row in cover.values[index] > 0 ? ink * (cover.values[index] * clip(column, row)) : .zero }
    }

    func fill(_ shape: LoomContextCanvas.Shape) { blend(state.fill, over: cover(shape)) }

    func stroke(_ shape: LoomContextCanvas.Shape, width: CGFloat) {
        guard width > 0, unit > 0 else { return }
        let look = LoomShapeLayer.Look(path: LoomShapePath(), fill: nil, stroke: state.stroke, lineWidth: width, cap: state.cap, join: state.join,
                                       miterLimit: 10, rule: .winding, strokeStart: 0, strokeEnd: 1, scale: 1)
        var drawn = lines(shape)
        if !state.dash.isEmpty { drawn = Self.dashed(drawn, state.dash, measured: LoomLayerRaster.polylines(Self.chorded(path(shape)), unit: 1)) }
        let outlines = LoomLayerRaster.outline(drawn, look, unit: unit)
        let polygons = outlines.map { polygon in LoomLayerRaster.oriented(polygon.map(device)) }
        blend(state.stroke, over: cover(polygons, evenOdd: false))
    }

    private static func chorded(_ path: LoomShapePath) -> LoomShapePath {
        var result = LoomShapePath(), start = CGPoint.zero, last = CGPoint.zero
        func add(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, _ depth: Int) {
            let across = d.x - a.x, down = d.y - a.y, chord = hypot(across, down)
            func off(_ p: CGPoint) -> CGFloat { chord > 0 ? abs((p.x - a.x) * down - (p.y - a.y) * across) / chord : hypot(p.x - a.x, p.y - a.y) }
            guard depth < 8, off(b) > 0.6 || off(c) > 0.6 else { return result.elements.append(.line(d)) }
            func middle(_ p: CGPoint, _ q: CGPoint) -> CGPoint { CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2) }
            let ab = middle(a, b), bc = middle(b, c), cd = middle(c, d)
            let abc = middle(ab, bc), bcd = middle(bc, cd), half = middle(abc, bcd)
            add(a, ab, abc, half, depth + 1)
            add(half, bcd, cd, d, depth + 1)
        }
        for element in path.elements {
            switch element {
            case let .move(point):
                result.elements.append(element)
                (start, last) = (point, point)
            case let .line(point):
                result.elements.append(element)
                last = point
            case let .curve(first, second, end):
                add(last, first, second, end, 0)
                last = end
            case .close:
                result.elements.append(element)
                last = start
            }
        }
        return result
    }

    private static func length(_ line: LoomLayerRaster.Line) -> CGFloat {
        let walk = line.closed ? line.points + [line.points[0]] : line.points
        return zip(walk, walk.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    private static func dashed(_ lines: [LoomLayerRaster.Line], _ pattern: [CGFloat], measured: [LoomLayerRaster.Line]) -> [LoomLayerRaster.Line] {
        let lengths = pattern.count % 2 == 0 ? pattern : pattern + pattern
        let total = lengths.reduce(0, +)
        guard total > 0.001, total.isFinite, lengths.allSatisfy({ $0 >= 0 }) else { return lines }
        var result: [LoomLayerRaster.Line] = []
        for (number, line) in lines.enumerated() {
            let walk = line.closed ? line.points + [line.points[0]] : line.points
            let chords = number < measured.count ? length(measured[number]) : 0
            let stretch = chords > 0 ? min(1.05, max(1, length(line) / chords)) : 1
            var index = 0, left = lengths[0] * stretch, dash: [CGPoint] = []
            for (a, b) in zip(walk, walk.dropFirst()) {
                let length = hypot(b.x - a.x, b.y - a.y)
                guard length > 0, length < 100_000 else { continue }
                func point(_ at: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * at / length, y: a.y + (b.y - a.y) * at / length) }
                var travelled: CGFloat = 0
                while travelled < length {
                    let step = min(left, length - travelled), isOn = index % 2 == 0
                    if isOn, dash.isEmpty { dash = [point(travelled)] }
                    travelled += step
                    left -= step
                    if isOn { dash.append(point(travelled)) }
                    guard left <= 0 else { continue }
                    if !dash.isEmpty { result.append(LoomLayerRaster.Line(points: dash)) }
                    dash = []
                    index = (index + 1) % lengths.count
                    left = lengths[index] * stretch
                }
            }
            if !dash.isEmpty { result.append(LoomLayerRaster.Line(points: dash)) }
        }
        return result
    }

    private func narrow(to cover: Cover?) {
        guard var cover else {
            (state.box, state.cover) = (.zero, nil)
            return
        }
        if state.cover != nil, let (columns, rows) = pixels(cover.box) {
            let clip = Clip(state)
            var index = 0
            for row in rows {
                for column in columns {
                    cover.values[index] *= clip(column, row)
                    index += 1
                }
            }
        }
        (state.box, state.cover) = (cover.box, cover.values)
    }

    func clip(to shape: LoomContextCanvas.Shape) {
        if case let .rect(rect) = shape, isUpright, state.cover == nil {
            let area = LoomLayerRaster.box(rect.standardized, state.transform)
            let edges = [area.minX, area.minY, area.maxX, area.maxY]
            if edges.allSatisfy({ abs($0 - $0.rounded()) < 0.001 }) {
                let shared = area.integral.intersection(state.box)
                state.box = shared.isNull ? .zero : shared
                return
            }
        }
        narrow(to: cover(shape))
    }

    func clip(to rect: CGRect, mask: LoomPixelImage) {
        let area = LoomLayerRaster.box(rect, state.transform).integral.intersection(state.box)
        guard rect.width > 0, rect.height > 0, unit > 0, let (columns, rows) = pixels(area), let grid = LoomPixelGrid(mask) else { return narrow(to: nil) }
        let inverse = state.transform.inverted(), edge = LoomLayerRaster.Round(rect, radius: 0, state.transform)
        let across = CGFloat(grid.width) / rect.width, down = CGFloat(grid.height) / rect.height
        var values: [Float] = []
        values.reserveCapacity(columns.count * rows.count)
        for row in rows {
            for column in columns {
                let point = LoomLayerRaster.apply(inverse, CGPoint(x: CGFloat(column) + 0.5, y: CGFloat(row) + 0.5))
                let inside = edge.coverage(point).x
                values.append(inside > 0 ? inside * grid.smooth((point.x - rect.minX) * across, (rect.maxY - point.y) * down).w : 0)
            }
        }
        narrow(to: Cover(box: area, values: values))
    }

    private func composite(_ image: LoomPixelImage, in frame: CGRect) {
        let box = LoomLayerRaster.box(frame, state.transform), clip = Clip(state), size = CGSize(width: image.width, height: image.height)
        let whole = CGRect(origin: CGPoint(x: box.minX.rounded(), y: box.minY.rounded()), size: size)
        let isAligned = isUpright && state.transform.a > 0 && state.transform.d > 0 && [box.minX - whole.minX, box.minY - whole.minY, box.width - size.width, box.height - size.height].allSatisfy { abs($0) < 0.001 }
        let area = (isAligned ? whole : box.integral).intersection(state.box)
        guard let (columns, rows) = pixels(area) else { return }
        if isAligned {
            guard let grid = LoomPixelGrid(image) else { return }
            let start = Int(whole.minY) * grid.bytesPerRow + Int(whole.minX) * 4
            canvas.blend(columns, rows) { _, column, row in
                let color = grid.pixels[pixel: row * grid.bytesPerRow + column * 4 - start]
                return color.w > 0 ? LoomPixelGrid.color(color) * clip(column, row) : .zero
            }
        } else if var scratch = LoomLayerCanvas(covering: area) {
            LoomLayerRaster.draw(image, in: frame, into: &scratch, state.transform, nearest: false, tint: nil, clip: nil)
            canvas.blend(columns, rows) { index, column, row in scratch.pixels[index].w > 0 ? scratch.color(index) * clip(column, row) : .zero }
        }
    }

    func draw(_ text: LoomContextText, dirtyRect: CGRect) {
        switch text.storage {
        case let .point(label, point):
            show(label, at: point, width: .greatestFiniteMagnitude, dirtyRect: dirtyRect)
        case let .rect(label, rect):
            save()
            clip(to: .rect(rect))
            show(label, at: rect.origin, width: rect.width, dirtyRect: dirtyRect)
            restore()
        case let .lines(layout, pictures, point):
            guard unit > 0 else { return }
            if let layout, CGRect(origin: point, size: layout.size).insetBy(dx: -2, dy: -2).intersects(dirtyRect), let picture = LoomContextTexts.picture(of: layout, scale: unit) {
                show(picture, at: point, dirtyRect: dirtyRect)
            }
            for picture in pictures { show(picture, at: point, dirtyRect: dirtyRect) }
        }
    }

    private func show(_ label: LoomCoreTextBackend.Label, at point: CGPoint, width: CGFloat, dirtyRect: CGRect) {
        guard unit > 0, label.length > 0, let picture = texts.picture(of: label, width: width, scale: unit) else { return }
        show(picture, at: point, dirtyRect: dirtyRect)
    }

    private func show(_ picture: LoomContextTexts.Picture, at point: CGPoint, dirtyRect: CGRect) {
        var frame = picture.frame.offsetBy(dx: point.x, dy: point.y)
        guard frame.intersects(dirtyRect) else { return }
        if isUpright, state.transform.a > 0, state.transform.d > 0 {
            let corner = device(frame.origin)
            let snapped = CGPoint(x: corner.x.rounded(), y: corner.y.rounded())
            frame.origin = LoomLayerRaster.apply(state.transform.inverted(), snapped)
        }
        composite(picture.image, in: frame)
    }

    func draw(_ ink: LoomContextInk, dirtyRect: CGRect) {
        let scale = unit, whole = CGRect(origin: .zero, size: ink.size)
        guard scale > 0 else { return }
        let shared = whole.intersection(dirtyRect).intersection(LoomLayerRaster.box(state.box, state.transform.inverted()))
        guard !shared.isNull, !shared.isEmpty else { return }
        let left = (shared.minX * scale).rounded(.down), top = (shared.minY * scale).rounded(.down)
        let right = (shared.maxX * scale).rounded(.up), bottom = (shared.maxY * scale).rounded(.up)
        let region = CGRect(x: left / scale, y: top / scale, width: (right - left) / scale, height: (bottom - top) / scale)
        if let backend = LoomPictureBackends.current as? LoomContextPictureBackend {
            guard let image = backend.image(of: ink.scene, region: region, scale: scale) else { return }
            composite(image, in: region)
        } else if let image = ink.renderedImage(scale: scale) {
            composite(image, in: whole)
        }
    }
}
#endif
