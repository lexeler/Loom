#if !os(Android)
import CLoomHost
import Foundation
import Loom2D
import LoomCore

final class GamePictures {
    private enum Key: Hashable {
        case sprite(atlas: String, part: LoomPixelRect, flipped: Bool, width: Int, height: Int)
        case tiles(map: ObjectIdentifier, layers: Int, chunk: Int, part: LoomPixelRect)
        case tile(atlas: String, part: LoomPixelRect, flips: UInt32, degrees: Double, ink: LoomTileInk, width: Int, height: Int)
        case backdrop(atlas: String, ink: LoomTileInk, columns: Int, rows: Int, width: Int, height: Int)
    }

    private final class Raster {
        private var image: UInt32?
        private(set) var width = 0
        private(set) var height = 0
        var tiles = (change: 0, atlases: 0)
        var asked = (width: 0, height: 0)
        var turn = 0
        var waitingSince = Int.max
        var bytes: Int { image == nil ? 0 : width * height * 4 }

        func show(_ pixels: LoomGamePixels?, width: Int, height: Int) {
            (self.width, self.height) = (width, height)
            guard let pixels else { return close() }
            let shown = image ?? loom_image_create()
            image = shown
            if !loom_image_show(shown, UInt32(width), UInt32(height), pixels.bytes, pixels.bytes.count) { close() }
        }

        func paint(_ canvas: Canvas, _ place: CGRect, opacity: Double = 1) {
            guard let image else { return }
            var flat = canvas
            flat.alpha *= opacity
            flat.t = Affine()
            _ = flat.image(image, place, picture: place, Radii(), time: 0, tint: nil)
        }

        private func close() {
            if let image { loom_image_close(image) }
            image = nil
        }

        deinit { close() }
    }

    private struct Place {
        let rect: CGRect
        let width: Int
        let height: Int
    }

    static let longestSide = 2048
    static let longestPart = 1024
    static let spareBytes = 32 << 20
    static let sceneryBytes = 128 << 20

    private let simulation: LoomPhysicsSimulation
    private let images: Images
    private var rasters: [Key: Raster] = [:]
    private var atlases: [String: LoomGamePixels] = [:]
    private var budget = LoomPictureBudget<String>(most: LoomTilemapPicture.mostSheetBytes)
    private var ready: Set<String> = []
    private var complaints: Set<String> = []
    private var clocks: [ObjectIdentifier: (clock: LoomSceneryClock, turn: Int)] = [:]
    private var isDrawn = false
    private var scenery = 0
    private(set) var drawn = 0

    init(_ simulation: LoomPhysicsSimulation, _ images: Images) { (self.simulation, self.images) = (simulation, images) }

    var count: Int { rasters.count }

    func paint(_ element: Element, _ canvas: Canvas, _ bounds: CGRect, turn: Int, time: Double, visible: Area) -> Double? {
        if let sprite = simulation.sprite(of: element) {
            paint(sprite, canvas, bounds, turn: turn, visible: visible)
            return nil
        }
        let id = ObjectIdentifier(element), scale = simulation.timeScale(of: element)
        var clock = clocks[id]?.clock ?? LoomSceneryClock()
        guard let map = simulation.tilemap(of: element, time: clock.advance(to: time, by: scale)) else { return nil }
        let pause = scale > 0 ? map.nextFrame.map { $0 / scale } : nil
        clock.waits(pause)
        clocks[id] = (clock, turn)
        return paint(map, id, canvas, turn: turn, visible: visible) ? pause : 0
    }

    func finish(turn: Int) {
        defer { (isDrawn, scenery) = (false, 0) }
        clocks = clocks.filter { $0.value.turn == turn }
        guard isDrawn else {
            rasters.removeAll()
            atlases.removeAll()
            ready.removeAll()
            budget.clear()
            return
        }
        for key in budget.finish() { atlases[key] = nil }
        guard rasters.values.reduce(0, { $0 + ($1.turn == turn ? 0 : $1.bytes) }) > Self.spareBytes else { return }
        var spare = 0
        for (key, raster) in rasters.filter({ $0.value.turn != turn }).sorted(by: { $0.value.turn > $1.value.turn }) {
            spare += raster.bytes
            if spare > Self.spareBytes { rasters[key] = nil }
        }
    }

    private func place(_ rect: CGRect, _ canvas: Canvas, visible: Area) -> Place? {
        let area = canvas.t.area(rect), scale = canvas.scale, limit = Double(Self.longestSide)
        let width = (area.width * scale - 0.01).rounded(.up), height = (area.height * scale - 0.01).rounded(.up)
        guard area.touches(visible), width > 0, height > 0, width.isFinite, height.isFinite else { return nil }
        let shown = CGRect(x: (area.left * scale).rounded() / scale, y: (area.top * scale).rounded() / scale, width: width / scale, height: height / scale)
        return Place(rect: shown, width: Int(min(limit, width)), height: Int(min(limit, height)))
    }

    private func paint(_ sprite: LoomSpritePicture, _ canvas: Canvas, _ bounds: CGRect, turn: Int, visible: Area) {
        isDrawn = true
        guard let place = place(bounds, canvas, visible: visible), let atlas = pixels(sprite.atlas) else { return }
        let key = Key.sprite(atlas: sprite.atlas.key, part: sprite.part, flipped: sprite.flipped, width: place.width, height: place.height)
        let raster = rasters[key] ?? Raster()
        if rasters[key] == nil {
            drawn += 1
            raster.show(atlas.scaled(sprite.part, width: place.width, height: place.height, flipped: sprite.flipped), width: place.width, height: place.height)
            rasters[key] = raster
        }
        raster.turn = turn
        raster.paint(canvas, place.rect)
    }

    private func paint(_ map: LoomTilemapPicture, _ id: ObjectIdentifier, _ canvas: Canvas, turn: Int, visible: Area) -> Bool {
        isDrawn = true
        var limit = LoomTilemapPicture.chunkDrawsPerFrame, isDone = true
        let loaded = map.atlases.count(where: isReady)
        var pending: [(raster: Raster, chunk: LoomTilemapPicture.Chunk, part: LoomPixelRect, place: Place)] = []
        func update(_ raster: Raster, _ chunk: LoomTilemapPicture.Chunk, _ part: LoomPixelRect, _ place: Place) {
            drawn += 1
            raster.show(map.pixels(of: chunk, part, width: place.width, height: place.height) { self.sheet(map.atlases[$0]) }, width: place.width, height: place.height)
            raster.tiles = (chunk.change, loaded)
            raster.waitingSince = .max
        }
        func prepare(_ chunk: LoomTilemapPicture.Chunk) -> [(Raster, CGRect)] {
            parts(of: chunk, map, canvas).compactMap { part, rect in
                guard let place = place(rect, canvas, visible: visible) else { return nil }
                let key = Key.tiles(map: id, layers: chunk.part, chunk: chunk.index, part: part), known = rasters[key], raster = known ?? Raster()
                if known == nil || raster.tiles != (chunk.change, loaded) || (raster.width, raster.height) != (place.width, place.height) {
                    let rests = raster.tiles != (chunk.change, loaded) || raster.asked == (place.width, place.height)
                    raster.asked = (place.width, place.height)
                    if known == nil || GlassHost.capturing {
                        if limit > pending.count { limit -= 1 }
                        update(raster, chunk, part, place)
                    } else if rests {
                        raster.waitingSince = min(raster.waitingSince, turn)
                        let position = pending.firstIndex { $0.raster.waitingSince > raster.waitingSince } ?? pending.count
                        if pending.count == limit { isDone = false }
                        if position < limit {
                            if pending.count == limit { pending.removeLast() }
                            pending.insert((raster, chunk, part, place), at: position)
                        }
                    } else {
                        isDone = false
                    }
                } else {
                    raster.waitingSince = .max
                }
                rasters[key] = raster
                raster.turn = turn
                return (raster, place.rect)
            }
        }
        let chunks = map.parts.map { part -> [(Raster, CGRect)] in
            guard case let .chunks(chunks) = part else { return [] }
            return chunks.flatMap(prepare)
        }
        for item in pending { update(item.raster, item.chunk, item.part, item.place) }
        for (part, chunks) in zip(map.parts, chunks) {
            switch part {
            case .chunks: for (raster, rect) in chunks { raster.paint(canvas, rect) }
            case let .tiles(tiles): for tile in tiles { paint(tile, map.atlases[tile.sheet], canvas, turn: turn, visible: visible) }
            case let .backdrop(backdrop): paint(backdrop, map.atlases[backdrop.sheet], canvas, turn: turn, visible: visible)
            case let .color(color, frame): canvas.fill(frame, Ink(rgba: color))
            }
        }
        return isDone
    }

    private func paint(_ tile: LoomTilemapPicture.Tile, _ atlas: LoomGameAtlas, _ canvas: Canvas, turn: Int, visible: Area) {
        guard tile.frame.width > 0 else { return }
        let scale = canvas.t.area(tile.frame).width * canvas.scale / tile.frame.width
        let (width, height) = tile.pixelSize(scale: scale, limit: scenery < Self.sceneryBytes / 2 ? Self.longestPart : Self.longestPart / 4)
        let box = LoomGamePixels.box(width: width, height: height, degrees: tile.degrees)
        guard let place = place(tile.turnedFrame(width: width, height: height), canvas, visible: visible) else { return }
        let key = Key.tile(atlas: atlas.key, part: tile.part, flips: tile.flips, degrees: tile.degrees, ink: tile.ink, width: width, height: height)
        let raster = rasters[key] ?? Raster()
        guard rasters[key] != nil || sheet(atlas) != nil, admits(raster, box.width * box.height * 4, turn: turn) else { return }
        if rasters[key] == nil, let sheet = sheet(atlas) {
            drawn += 1
            raster.show(sheet.turned(tile.part, width: width, height: height, flips: tile.flips, degrees: tile.degrees)?.inked(tile.ink), width: box.width, height: box.height)
            rasters[key] = raster
        }
        raster.turn = turn
        raster.paint(canvas, place.rect, opacity: tile.opacity)
    }

    private func admits(_ raster: Raster, _ bytes: Int, turn: Int) -> Bool {
        guard raster.turn != turn || raster.bytes == 0 else { return true }
        guard scenery + bytes <= Self.sceneryBytes else { return false }
        scenery += bytes
        return true
    }

    private func paint(_ backdrop: LoomTilemapPicture.Backdrop, _ atlas: LoomGameAtlas, _ canvas: Canvas, turn: Int, visible: Area) {
        guard let size = size(of: atlas) else { return }
        guard let tiling = backdrop.tiling(width: size.width, height: size.height) else { return complain("the image layer with \(atlas.image) repeats too often in view and is left out") }
        for frame in tiling.frames {
            guard let place = place(frame, canvas, visible: visible) else { continue }
            let key = Key.backdrop(atlas: atlas.key, ink: backdrop.ink, columns: tiling.columns, rows: tiling.rows, width: place.width, height: place.height), raster = rasters[key] ?? Raster()
            guard rasters[key] != nil || sheet(atlas) != nil, admits(raster, place.width * place.height * 4, turn: turn) else { return }
            if rasters[key] == nil, let sheet = sheet(atlas)?.repeated(columns: tiling.columns, rows: tiling.rows) {
                drawn += 1
                raster.show(sheet.scaled(LoomPixelRect(x: 0, y: 0, width: sheet.width, height: sheet.height), width: place.width, height: place.height)?.inked(backdrop.ink), width: place.width, height: place.height)
                rasters[key] = raster
            }
            raster.turn = turn
            raster.paint(canvas, place.rect, opacity: backdrop.opacity)
        }
    }

    private func parts(of chunk: LoomTilemapPicture.Chunk, _ map: LoomTilemapPicture, _ canvas: Canvas) -> [(LoomPixelRect, CGRect)] {
        let area = canvas.t.area(chunk.frame), limit = Double(Self.longestPart)
        func cuts(_ side: Double, _ texels: Int) -> [Int] {
            let pixels = side * canvas.scale
            let count = pixels.isFinite ? min(texels, max(1, Int(min(Double(texels), (pixels / limit).rounded(.up))))) : 1
            return (0...count).map { $0 * texels / count }
        }
        let columns = cuts(area.width, map.chunkWidth), rows = cuts(area.height, map.chunkHeight)
        let x = chunk.frame.width / CGFloat(map.chunkWidth), y = chunk.frame.height / CGFloat(map.chunkHeight)
        return zip(rows, rows.dropFirst()).flatMap { top, bottom in
            zip(columns, columns.dropFirst()).map { left, right in
                (LoomPixelRect(x: left, y: top, width: right - left, height: bottom - top),
                 CGRect(x: chunk.frame.minX + CGFloat(left) * x, y: chunk.frame.minY + CGFloat(top) * y, width: CGFloat(right - left) * x, height: CGFloat(bottom - top) * y))
            }
        }
    }

    private func complain(_ text: String) {
        if complaints.insert(text).inserted { Log.warn(text) }
    }

    private func size(of atlas: LoomGameAtlas) -> (width: Int, height: Int)? {
        if let size = atlas.size { return size }
        guard case let .bitmap(id, _)? = images.art(atlas.image), loom_image_state(id) == 1 else { return nil }
        let size = (width: Int(loom_image_width(id)), height: Int(loom_image_height(id)))
        return size.width > 0 && size.height > 0 ? size : nil
    }

    private func isReady(_ atlas: LoomGameAtlas) -> Bool {
        if ready.contains(atlas.key) { return true }
        guard size(of: atlas) != nil else { return false }
        ready.insert(atlas.key)
        return true
    }

    private func sheet(_ atlas: LoomGameAtlas) -> LoomGamePixels? {
        guard let size = size(of: atlas) else { return nil }
        guard budget.admits(atlas.key, size.width * size.height * 4) else {
            complain("the pictures of a tile map need more than \(LoomTilemapPicture.mostSheetBytes >> 20) MB at once, \(atlas.image) is left out")
            return nil
        }
        return pixels(atlas)
    }

    private func pixels(_ atlas: LoomGameAtlas) -> LoomGamePixels? {
        if let known = atlases[atlas.key] { return known }
        let made = atlas.isDrawnInDocument ? atlas.pixels() : pixels(ofImage: atlas.image)
        if let made { atlases[atlas.key] = made }
        return made
    }

    private func pixels(ofImage name: String) -> LoomGamePixels? {
        guard case let .bitmap(id, _)? = images.art(name), loom_image_state(id) == 1 else { return nil }
        let width = Int(loom_image_width(id)), height = Int(loom_image_height(id))
        guard width > 0, height > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard loom_image_copy(id, &bytes, bytes.count) else { return nil }
        for pixel in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(pixel, pixel + 2) }
        return LoomGamePixels(width: width, height: height, bytes: bytes)
    }
}
#endif
