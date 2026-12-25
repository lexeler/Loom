import Foundation
import LoomCore
import LoomGame
import LoomUI

final class LoomSceneryLayers {
    struct ChunkKey: Hashable {
        let part: Int
        let index: Int
    }

    struct TileKey: Hashable {
        let sheet: String
        let ink: LoomTileInk
        let part: LoomPixelRect
        let flips: UInt32
        let degrees: Double
        let width: Int
        let height: Int
    }

    static let framesPerSecond = 30.0
    static let mostBytes = 128 << 20
    static let longestSide = 1024

    var hosts: [LoomPluginLayer] = []
    var chunks: [ChunkKey: LoomTilemapLayers.Chunk] = [:]
    var tiles: [Int: [LoomPluginLayer]] = [:]
    var images: [TileKey: CGImage] = [:]
    var budget = LoomPictureBudget<TileKey>(most: LoomSceneryLayers.mostBytes)
    var clock = LoomSceneryClock()
    var isMoving = false

    var isEmpty: Bool { hosts.isEmpty }

    func redraw() {
        for key in chunks.keys { chunks[key]?.change = 0 }
        forgetImages()
    }

    func finish() {
        for key in budget.finish() { images[key] = nil }
    }

    private func forgetImages() {
        images.removeAll()
        budget.clear()
    }

    func clear() {
        forgetImages()
        for host in hosts { host.removeFromSuperlayer() }
        (hosts, chunks, tiles, isMoving) = ([], [:], [:], false)
    }
}

extension LoomPhysicsPlugin {
    func showScenery(_ t: LoomGameRules2D.Tilemap) {
        guard let layers = t.layers else { return }
        let scenery = layers.scenery
        let time = scenery.clock.advance(to: ProcessInfo.processInfo.systemUptime, by: config.paused ? 0 : game.clock.timeScale)
        let picture = LoomTilemapPicture(t, visible: visibleRect(), isFollowed: cameraView != nil, arts: [:], time: time)
        scenery.clock.waits(picture.nextFrame.map { $0 / max(game.clock.timeScale, 0.001) })
        scenery.isMoving = picture.nextFrame != nil
        layers.pendingChunks = false
        game.frame += 1
        LoomLayerTransaction.begin(animated: false)
        for chunk in layers.chunks.values where chunk.attached { chunk.layer.removeFromSuperlayer() }
        layers.chunks.removeAll()
        layers.visible = SIMD4(0, 0, -1, -1)
        while scenery.hosts.count < picture.parts.count {
            let host = LoomPlainLayer.make()
            host.actions = ["sublayers": NSNull(), "bounds": NSNull(), "position": NSNull()]
            host.anchorPoint = .zero
            layers.root.addSublayer(host)
            scenery.hosts.append(host)
        }
        while scenery.hosts.count > picture.parts.count {
            scenery.hosts.removeLast().removeFromSuperlayer()
            scenery.tiles[scenery.hosts.count] = nil
        }
        var draws = 0
        for (n, part) in picture.parts.enumerated() {
            switch part {
            case let .chunks(chunks):
                place(0, in: n, of: scenery)
                for chunk in chunks { show(chunk, of: picture, in: scenery.hosts[n], layers, draws: &draws) }
            case let .tiles(tiles):
                let shown = tiles.compactMap { tile in image(tile, picture.atlases[tile.sheet], scenery).map { ($0, tile) } }
                place(shown.count, in: n, of: scenery)
                for (layer, (image, tile)) in zip(scenery.tiles[n] ?? [], shown) { show(image.image, image.frame, Float(tile.opacity), on: layer) }
            case let .backdrop(backdrop):
                let atlas = picture.atlases[backdrop.sheet], source = game.atlases[atlas.key]
                let tiling = source.flatMap { backdrop.tiling(width: $0.width, height: $0.height) }
                let image = tiling.flatMap { self.picture(of: atlas, columns: $0.columns, rows: $0.rows, backdrop.ink, scenery) }
                place(image == nil ? 0 : tiling?.frames.count ?? 0, in: n, of: scenery)
                for (layer, frame) in zip(scenery.tiles[n] ?? [], tiling?.frames ?? []) { show(image, frame, Float(backdrop.opacity), on: layer) }
            case let .color(color, frame):
                place(1, in: n, of: scenery)
                if let layer = scenery.tiles[n]?.first {
                    show(nil, frame, 1, on: layer)
                    layer.backgroundColor = CGColor.loomSRGB(red: CGFloat(color >> 24) / 255, green: CGFloat(color >> 16 & 255) / 255, blue: CGFloat(color >> 8 & 255) / 255, alpha: CGFloat(color & 255) / 255)
                }
            }
        }
        for (key, chunk) in scenery.chunks where chunk.attached && chunk.lastSeen != game.frame {
            chunk.layer.removeFromSuperlayer()
            scenery.chunks[key]?.attached = false
        }
        scenery.finish()
        for key in game.sheetBudget.finish() { game.sheets[key] = nil }
        let budget = LoomGame2D.maxChunkImages[view?.trust ?? .untrusted] ?? 48
        if scenery.chunks.count > budget {
            let old = scenery.chunks.filter { !$0.value.attached }.sorted { $0.value.lastSeen < $1.value.lastSeen }
            for (key, _) in old.prefix(scenery.chunks.count - budget) { scenery.chunks[key] = nil }
        }
        var spare = 0
        for (key, chunk) in scenery.chunks.filter({ !$0.value.attached }).sorted(by: { $0.value.lastSeen > $1.value.lastSeen }) {
            spare += chunk.bytes
            if spare > LoomSceneryLayers.mostBytes { scenery.chunks[key] = nil }
        }
        LoomLayerTransaction.commit()
        startChunkFramesIfNeeded()
    }

    private func sheet(_ atlas: LoomGameAtlas) -> LoomGamePixels? {
        guard let image = game.atlases[atlas.key], game.sheetBudget.admits(atlas.key, image.width * image.height * 4) else { return nil }
        if let known = game.sheets[atlas.key] { return known }
        guard let made = Self.pixels(image) else { return nil }
        game.sheets[atlas.key] = made
        return made
    }

    static func pixels(_ image: CGImage) -> LoomGamePixels? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, width <= 16_384, height <= 16_384, width * height <= 1 << 26,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.makeImage()?.dataProvider?.data else { return nil }
        return LoomGamePixels(width: width, height: height, bytes: [UInt8](data as Data))
    }

    private func place(_ count: Int, in n: Int, of scenery: LoomSceneryLayers) {
        var layers = scenery.tiles[n] ?? []
        while layers.count < count {
            let layer = makeChunkLayer(.zero)
            scenery.hosts[n].addSublayer(layer)
            layers.append(layer)
        }
        while layers.count > count { layers.removeLast().removeFromSuperlayer() }
        scenery.tiles[n] = layers.isEmpty ? nil : layers
    }

    private func show(_ image: CGImage?, _ frame: CGRect, _ opacity: Float, on layer: LoomPluginLayer) {
        layer.contents = image
        layer.backgroundColor = nil
        if layer.frame != frame { layer.frame = frame }
        if layer.opacity != opacity { layer.opacity = opacity }
    }

    private func show(_ chunk: LoomTilemapPicture.Chunk, of picture: LoomTilemapPicture, in host: LoomPluginLayer, _ layers: LoomTilemapLayers, draws: inout Int) {
        let key = LoomSceneryLayers.ChunkKey(part: chunk.part, index: chunk.index)
        var known = layers.scenery.chunks[key] ?? LoomTilemapLayers.Chunk(layer: makeChunkLayer(chunk.frame))
        let size = picture.chunkSize(at: screenScale)
        if known.change != chunk.change || known.width != size.width {
            if draws < LoomGame2D.chunkDrawsPerFrame {
                let whole = LoomPixelRect(x: 0, y: 0, width: picture.chunkWidth, height: picture.chunkHeight)
                let made = picture.pixels(of: chunk, whole, width: size.width, height: size.height) { self.sheet(picture.atlases[$0]) }
                known.layer.contents = made.flatMap { Self.image($0.bytes, width: $0.width, height: $0.height) }
                (known.change, known.width, known.bytes) = (chunk.change, size.width, made?.bytes.count ?? 0)
                draws += 1
            } else {
                layers.pendingChunks = true
            }
        }
        if known.layer.frame != chunk.frame { known.layer.frame = chunk.frame }
        if known.layer.superlayer !== host { host.addSublayer(known.layer) }
        (known.attached, known.lastSeen) = (true, game.frame)
        layers.scenery.chunks[key] = known
    }

    private var screenScale: CGFloat { (view?.pixelsPerPoint ?? 2) * CGFloat(game.camera?.zoom ?? 1) }

    private func image(_ tile: LoomTilemapPicture.Tile, _ atlas: LoomGameAtlas, _ scenery: LoomSceneryLayers) -> (image: CGImage, frame: CGRect)? {
        var width = tile.part.width, height = tile.part.height
        if tile.degrees != 0 {
            (width, height) = tile.pixelSize(scale: screenScale, limit: LoomSceneryLayers.longestSide)
        }
        let key = LoomSceneryLayers.TileKey(sheet: atlas.key, ink: tile.ink, part: tile.part, flips: tile.flips, degrees: tile.degrees, width: width, height: height), frame = tile.turnedFrame(width: width, height: height)
        let box = LoomGamePixels.box(width: width, height: height, degrees: tile.degrees)
        guard scenery.budget.admits(key, box.width * box.height * 4) else { return nil }
        if let known = scenery.images[key] { return (known, frame) }
        guard let made = sheet(atlas)?.turned(tile.part, width: width, height: height, flips: tile.flips, degrees: tile.degrees)?.inked(tile.ink), let image = Self.image(made.bytes, width: made.width, height: made.height) else { return nil }
        scenery.images[key] = image
        return (image, frame)
    }

    private func picture(of atlas: LoomGameAtlas, columns: Int, rows: Int, _ ink: LoomTileInk, _ scenery: LoomSceneryLayers) -> CGImage? {
        guard let source = game.atlases[atlas.key] else { return nil }
        let width = source.width * columns, height = source.height * rows, whole = LoomPixelRect(x: 0, y: 0, width: width, height: height)
        let key = LoomSceneryLayers.TileKey(sheet: atlas.key, ink: ink, part: whole, flips: 0, degrees: 0, width: 0, height: 0)
        guard scenery.budget.admits(key, width * height * 4) else { return nil }
        if let known = scenery.images[key] { return known }
        guard let made = sheet(atlas)?.repeated(columns: columns, rows: rows).inked(ink) else { return nil }
        let image = Self.image(made.bytes, width: made.width, height: made.height)
        scenery.images[key] = image
        return image
    }
}
