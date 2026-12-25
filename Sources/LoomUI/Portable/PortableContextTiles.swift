#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry
import LoomNavigation

final class LoomContextPaintTiles {
    static let side = CGSize(width: 512, height: 256)

    private struct Place: Hashable {
        let column: Int
        let row: Int
    }

    private struct Tile {
        let layer: SimpleLayer
        var canvas: LoomLayerCanvas
        var stale: CGRect
    }

    private var tiles: [Place: Tile] = [:]
    private var size = CGSize.zero
    private var scale: CGFloat = 0
    private let texts = LoomContextTexts()
    var plan: LoomContextPaint?
    private(set) var paintedPixels = 0

    var isStale: Bool { tiles.values.contains { !$0.stale.isNull } }

    func invalidate(_ rect: CGRect) {
        for (place, tile) in tiles {
            let shared = rect.intersection(frame(of: place))
            guard !shared.isNull, !shared.isEmpty else { continue }
            tiles[place]?.stale = tile.stale.union(shared)
        }
    }

    func invalidate() { invalidate(CGRect(origin: .zero, size: size)) }

    func layers(size: CGSize, scale: CGFloat, visible: CGRect) -> [SimpleLayer] {
        if size != self.size || scale != self.scale {
            (self.size, self.scale, tiles) = (size, scale, [:])
        }
        let shown = visible.intersection(CGRect(origin: .zero, size: size))
        guard plan != nil, scale > 0, !shown.isNull, !shown.isEmpty, shown.maxX < 1e9, shown.maxY < 1e9 else { return [] }
        let near = shown.insetBy(dx: -shown.width, dy: -shown.height)
        tiles = tiles.filter { frame(of: $0.key).intersects(near) }
        var places: [Place] = []
        let side = Self.side
        for row in Int(shown.minY / side.height) ..< Int((shown.maxY / side.height).rounded(.up)) {
            for column in Int(shown.minX / side.width) ..< Int((shown.maxX / side.width).rounded(.up)) {
                let place = Place(column: column, row: row)
                guard let tile = tiles[place] ?? make(place) else { continue }
                tiles[place] = tile
                places.append(place)
            }
        }
        paint(places)
        return places.compactMap { tiles[$0]?.layer }.filter { $0.contents != nil }
    }

    private func frame(of place: Place) -> CGRect {
        let side = Self.side
        let whole = CGRect(x: CGFloat(place.column) * side.width, y: CGFloat(place.row) * side.height, width: side.width, height: side.height)
        return whole.intersection(CGRect(origin: .zero, size: size))
    }

    private func device(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale) }

    private func make(_ place: Place) -> Tile? {
        let frame = frame(of: place)
        guard !frame.isNull, let canvas = LoomLayerCanvas(covering: device(frame)) else { return nil }
        let layer = SimpleLayer()
        layer.contentsScale = scale
        let covered = canvas.frame
        layer.frame = CGRect(x: covered.minX / scale, y: covered.minY / scale, width: covered.width / scale, height: covered.height / scale)
        return Tile(layer: layer, canvas: canvas, stale: frame)
    }

    private func paint(_ places: [Place]) {
        let stale = places.compactMap { tiles[$0]?.stale }.filter { !$0.isNull }
        guard let plan, let first = stale.first else { return }
        let together = device(stale.dropFirst().reduce(first) { $0.union($1) }).integral
        if let whole = render(plan, together) {
            for place in places { take(whole, into: place) }
        } else {
            for place in places {
                guard let part = tiles[place]?.stale, !part.isNull, let canvas = render(plan, device(part).integral) else { continue }
                take(canvas, into: place)
            }
        }
    }

    private func render(_ plan: LoomContextPaint, _ region: CGRect) -> LoomLayerCanvas? {
        guard let canvas = LoomLayerCanvas(covering: region) else { return nil }
        paintedPixels += canvas.width * canvas.height
        let raster = LoomContextInkRaster(canvas: canvas, region: canvas.frame, scale: scale, texts: texts)
        let dirty = CGRect(x: canvas.frame.minX / scale, y: canvas.frame.minY / scale, width: canvas.frame.width / scale, height: canvas.frame.height / scale)
        plan.replay(on: LoomContextCanvas(raster: raster), dirtyRect: dirty)
        return raster.canvas
    }

    private func take(_ canvas: LoomLayerCanvas, into place: Place) {
        guard var tile = tiles[place] else { return }
        let shared = tile.canvas.frame.intersection(canvas.frame)
        tile.stale = .null
        guard !shared.isNull, !shared.isEmpty else { return }
        tile.canvas.replace(shared, with: canvas)
        tile.layer.contents = tile.canvas.isClear ? nil : tile.canvas.image()
        tiles[place] = tile
    }
}

public extension LoomView {
    func setContextualPaint(_ paint: LoomContextPaint?) {
        guard let contextPaint else { return }
        contextPaint.plan = paint
        contextPaint.invalidate()
        LoomHostMotion.requestFrame(in: window)
    }

    func setContextualPaint(_ paint: LoomContextPaint?, invalidating rect: CGRect) {
        guard let contextPaint else { return }
        contextPaint.plan = paint
        guard !rect.isNull, !rect.isEmpty else { return }
        contextPaint.invalidate(rect)
        LoomHostMotion.requestFrame(in: window)
    }

    func contextPaintLayers(visible: CGRect) -> [SimpleLayer] {
        contextPaint?.layers(size: bounds.size, scale: backingScaleFactor, visible: visible) ?? []
    }
}
#endif
