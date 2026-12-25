import Foundation
import LoomGame

public struct LoomAsepriteCompositedFrame: Equatable {
    public let duration: Int
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]
}

public struct LoomAsepriteSpriteBuild: Equatable {
    public let sheet: LoomSpriteSheet
    public let art: LoomPixelArt
}

extension LoomAsepriteDocument {
    public func compositedFrames() throws -> [LoomAsepriteCompositedFrame] {
        var composited: [LoomAsepriteCompositedFrame] = []
        composited.reserveCapacity(frames.count)
        try composeFrames { frame, canvas in
            var pixels = [UInt8](repeating: 0, count: canvas.count * 4)
            for i in canvas.indices where canvas[i] != 0 {
                let color = canvas[i]
                pixels[i * 4] = UInt8(truncatingIfNeeded: color >> 24)
                pixels[i * 4 + 1] = UInt8(truncatingIfNeeded: color >> 16)
                pixels[i * 4 + 2] = UInt8(truncatingIfNeeded: color >> 8)
                pixels[i * 4 + 3] = UInt8(truncatingIfNeeded: color)
            }
            composited.append(LoomAsepriteCompositedFrame(duration: frame.duration, width: width, height: height, pixels: pixels))
        }
        return composited
    }

    private func composeFrames(_ body: (Frame, [UInt32]) -> Void) throws {
        let cells = width * height
        guard cells * 4 * frames.count <= LoomAseprite.maxComposite else {
            throw LoomAsepriteError("aseprite frames composite to more than \(LoomAseprite.maxComposite >> 20) MB")
        }
        let tree = LayerTree(self)
        guard drawnPixels(tree) <= LoomAseprite.maxDrawn else { throw LoomAsepriteError("aseprite cels cover more than \(LoomAseprite.maxDrawn) pixels in total") }
        let colors = indexedColors(clearing: transparentIndex), backgroundColors = indexedColors(clearing: nil)
        for frame in frames {
            var canvas = [UInt32](repeating: 0, count: cells), cels = [[Cel]](repeating: [], count: layers.count)
            for cel in frame.cels where tree.isShown[cel.layer] { cels[cel.layer].append(cel) }
            try compose(tree.top, of: tree, cels: cels, colors: (colors, backgroundColors), into: &canvas)
            body(frame, canvas)
        }
    }

    private func compose(_ siblings: [Int], of tree: LayerTree, cels: [[Cel]], colors: (clear: [UInt32], background: [UInt32]), into canvas: inout [UInt32]) throws {
        var items: [(order: Int, zIndex: Int, layer: Int, cel: Cel?)] = []
        for (order, layer) in siblings.enumerated() {
            if tree.children[layer].isEmpty {
                items += cels[layer].map { (order + $0.zIndex, $0.zIndex, layer, $0) }
            } else if tree.isShown[layer] {
                items.append((order, 0, layer, nil))
            }
        }
        items.sort { $0.order < $1.order || ($0.order == $1.order && $0.zIndex < $1.zIndex) }
        for item in items {
            let layer = layers[item.layer]
            let source = item.cel.flatMap { resolvedCel($0, chain: 0) }
            guard source != nil || item.cel == nil && tree.draws(item.layer, cels) else { continue }
            guard let mode = LoomAsepriteBlendMode(rawValue: layer.blendMode, isGray: depth == 16) else {
                throw LoomAsepriteError("aseprite layer \(layer.name) has blend mode \(layer.blendMode), which this reader doesn't know")
            }
            if let cel = item.cel, let source {
                guard depth != 8 || !palette.isEmpty else { throw LoomAsepriteError("aseprite indexed sprite is missing its palette chunk") }
                draw(source, placedAs: cel, colors: layer.isBackground ? colors.background : colors.clear, mode: mode, into: &canvas)
            } else if !tree.needsPicture[item.layer] {
                try compose(tree.children[item.layer], of: tree, cels: cels, colors: colors, into: &canvas)
            } else {
                var picture = [UInt32](repeating: 0, count: canvas.count), blender = Blender(opacity: Float(layer.opacity) / 255, mode: mode)
                try compose(tree.children[item.layer], of: tree, cels: cels, colors: colors, into: &picture)
                for i in picture.indices where picture[i] != 0 { canvas[i] = blender.draw(picture[i], over: canvas[i]) }
            }
        }
    }

    private func drawnPixels(_ tree: LayerTree) -> Int {
        frames.reduce(0) { total, frame in
            var drawn = total, isCounted = [Bool](repeating: false, count: layers.count)
            for cel in frame.cels where tree.isShown[cel.layer] {
                guard let source = resolvedCel(cel, chain: 0) else { continue }
                drawn += source.width * source.height
                var group = tree.group[cel.layer]
                while let layer = group, !isCounted[layer] {
                    isCounted[layer] = true
                    if tree.needsPicture[layer] { drawn += width * height }
                    group = tree.group[layer]
                }
            }
            return drawn
        }
    }

    private func resolvedCel(_ cel: LoomAsepriteDocument.Cel, chain: Int) -> LoomAsepriteDocument.Cel? {
        if case let .linked(frame) = cel.kind {
            guard chain < frames.count + 1 else { return nil }
            guard frame < frames.count, let source = frames[frame].cels.first(where: { $0.layer == cel.layer }) else { return nil }
            return resolvedCel(source, chain: chain + 1)
        }
        return cel
    }

    private func draw(_ source: Cel, placedAs cel: Cel, colors: [UInt32], mode: LoomAsepriteBlendMode, into canvas: inout [UInt32]) {
        let columns = max(0, -cel.x) ..< max(0, -cel.x, min(source.width, width - cel.x))
        let rows = max(0, -cel.y) ..< max(0, -cel.y, min(source.height, height - cel.y))
        let opacity = Float(cel.opacity) / 255.0 * Float(layers[cel.layer].opacity) / 255.0
        var blender = Blender(opacity: opacity, mode: mode)
        let pixels = source.pixels
        switch depth {
        case 32:
            for row in rows {
                var from = (row * source.width + columns.lowerBound) * 4
                var to = (cel.y + row) * width + cel.x + columns.lowerBound
                for _ in columns {
                    let alpha = pixels[from + 3]
                    if alpha != 0 {
                        let color = UInt32(pixels[from]) << 24 | UInt32(pixels[from + 1]) << 16 | UInt32(pixels[from + 2]) << 8 | UInt32(alpha)
                        canvas[to] = blender.draw(color, over: canvas[to])
                    }
                    from += 4
                    to += 1
                }
            }
        case 16:
            for row in rows {
                var from = (row * source.width + columns.lowerBound) * 2
                var to = (cel.y + row) * width + cel.x + columns.lowerBound
                for _ in columns {
                    let alpha = pixels[from + 1]
                    if alpha != 0 { canvas[to] = blender.draw(UInt32(pixels[from]) * 0x0101_0100 | UInt32(alpha), over: canvas[to]) }
                    from += 2
                    to += 1
                }
            }
        case 8:
            for row in rows {
                var from = row * source.width + columns.lowerBound
                var to = (cel.y + row) * width + cel.x + columns.lowerBound
                for _ in columns {
                    let color = colors[Int(pixels[from])]
                    if color != 0 { canvas[to] = blender.draw(color, over: canvas[to]) }
                    from += 1
                    to += 1
                }
            }
        default:
            return
        }
    }

    private func indexedColors(clearing transparent: Int?) -> [UInt32] {
        (0 ..< 256).map { index in
            guard index < palette.count, index != transparent, palette[index] & 0xFF != 0 else { return 0 }
            return palette[index]
        }
    }
}

private struct LayerTree {
    private(set) var isShown: [Bool] = []
    private(set) var top: [Int] = []
    private(set) var children: [[Int]]
    private(set) var group: [Int?]
    private(set) var needsPicture: [Bool] = []

    init(_ document: LoomAsepriteDocument) {
        let layers = document.layers
        children = [[Int]](repeating: [], count: layers.count)
        group = [Int?](repeating: nil, count: layers.count)
        var parents: [Int] = []
        for (index, layer) in layers.enumerated() {
            parents.removeLast(max(0, parents.count - layer.childLevel))
            isShown.append(layer.visible && !parents.contains { !isShown[$0] })
            if document.compositesGroups, let parent = parents.last(where: { layers[$0].kind == .group }) {
                group[index] = parent
                children[parent].append(index)
            } else {
                top.append(index)
            }
            parents.append(index)
        }
        needsPicture = [Bool](repeating: false, count: layers.count)
        for index in layers.indices.reversed() where layers[index].kind == .group {
            needsPicture[index] = layers[index].opacity != 255 || layers[index].blendMode != 0
                || children[index].contains { layers[$0].kind == .group ? needsPicture[$0] : layers[$0].blendMode != 0 }
        }
    }

    func draws(_ layer: Int, _ cels: [[LoomAsepriteDocument.Cel]]) -> Bool {
        !cels[layer].isEmpty || children[layer].contains { draws($0, cels) }
    }
}

private struct Blender {
    private let opacity: Float
    private let mode: LoomAsepriteBlendMode
    private let isOpaque: Bool
    private var source: UInt32 = 0
    private var backdrop: UInt32 = 0
    private var blended: UInt32 = 0

    init(opacity: Float, mode: LoomAsepriteBlendMode) {
        self.opacity = opacity
        self.mode = mode
        isOpaque = opacity == 1
    }

    @inline(__always)
    mutating func draw(_ color: UInt32, over pixel: UInt32) -> UInt32 {
        if isOpaque, pixel & 0xFF == 0 || mode == .normal && color & 0xFF == 0xFF { return color }
        if color != source || pixel != backdrop {
            source = color
            backdrop = pixel
            blended = blend(color, over: pixel)
        }
        return blended
    }

    private func blend(_ color: UInt32, over pixel: UInt32) -> UInt32 {
        let sourceAlpha = Float(color & 0xFF) * opacity / 255.0
        let backdropAlpha = Float(pixel & 0xFF) / 255.0
        let alpha = sourceAlpha + backdropAlpha * (1 - sourceAlpha)
        guard alpha > 0 else { return pixel }
        var result = UInt32(alpha * 255.0 + 0.5)
        guard mode != .normal else {
            for shift in [UInt32(8), 16, 24] {
                let s = Float((color >> shift) & 0xFF), d = Float((pixel >> shift) & 0xFF)
                result |= UInt32((s * sourceAlpha + d * backdropAlpha * (1 - sourceAlpha)) / alpha + 0.5) << shift
            }
            return result
        }
        let source = LoomAsepriteColor(r: Float((color >> 24) & 0xFF) / 255, g: Float((color >> 16) & 0xFF) / 255, b: Float((color >> 8) & 0xFF) / 255)
        let back = LoomAsepriteColor(r: Float((pixel >> 24) & 0xFF) / 255, g: Float((pixel >> 16) & 0xFF) / 255, b: Float((pixel >> 8) & 0xFF) / 255)
        let mixed = mode.mix(backdrop: back, source: source)
        let sourceShare = sourceAlpha * (1 - backdropAlpha) / alpha
        let blendShare = sourceAlpha * backdropAlpha / alpha
        let backdropShare = backdropAlpha * (1 - sourceAlpha) / alpha
        func mixedByte(_ own: Float, _ blend: Float, _ behind: Float) -> UInt32 {
            UInt32(min(1, max(0, own * sourceShare + blend * blendShare + behind * backdropShare)) * 255.0 + 0.5)
        }
        result |= mixedByte(source.r, mixed.r, back.r) << 24
        result |= mixedByte(source.g, mixed.g, back.g) << 16
        result |= mixedByte(source.b, mixed.b, back.b) << 8
        return result
    }
}

private struct ColorTable {
    private static let slotCount = 256
    private var slotColors = [UInt32](repeating: 0, count: slotCount)
    private var slotIndices = [UInt8](repeating: 0, count: slotCount)
    private var overflow = Set<UInt32>()
    private(set) var colors: [UInt32] = []

    var count: Int { colors.count + overflow.count }

    mutating func index(of color: UInt32) -> UInt8 {
        var slot = Int((color &* 0x9E37_79B1) >> 24)
        while slotColors[slot] != color {
            if slotColors[slot] == 0 {
                guard colors.count < LoomPixelArt.maxColors else {
                    overflow.insert(color)
                    return 0
                }
                colors.append(color)
                slotColors[slot] = color
                slotIndices[slot] = UInt8(colors.count)
                break
            }
            slot = (slot + 1) % Self.slotCount
        }
        return slotIndices[slot]
    }
}

extension LoomAsepriteDocument {
    public func makeSpriteSheet(named: String, columns: Int? = nil, margin: Int = 0, spacing: Int = 0, frameWidth: Int? = nil, frameHeight: Int? = nil) throws -> LoomAsepriteSpriteBuild {
        guard !frames.isEmpty else { throw LoomAsepriteError("aseprite has no frames") }
        let fw = frameWidth ?? width, fh = frameHeight ?? height
        guard fw >= 1, fh >= 1, fw <= LoomPixelArt.maxSide, fh <= LoomPixelArt.maxSide else {
            throw LoomAsepriteError("aseprite frame [\(fw), \(fh)] is too large for pixel art (limit \(LoomPixelArt.maxSide))")
        }
        let columns = columns ?? max(1, Int((Double(frames.count)).squareRoot().rounded()))
        let rows = (frames.count + columns - 1) / columns
        let atlasW = margin * 2 + columns * fw + (columns - 1) * spacing
        let atlasH = margin * 2 + rows * fh + (rows - 1) * spacing
        guard atlasW <= LoomPixelArt.maxSide, atlasH <= LoomPixelArt.maxSide else {
            throw LoomAsepriteError("aseprite atlas is \(atlasW) by \(atlasH), pixel art is limited to \(LoomPixelArt.maxSide)")
        }

        var table = ColorTable()
        var indices = [UInt8](repeating: 0, count: atlasW * atlasH)
        var frameIndex = 0
        try composeFrames { _, canvas in
            let originX = margin + frameIndex % columns * (fw + spacing)
            let originY = margin + frameIndex / columns * (fh + spacing)
            var from = 0
            var lastColor: UInt32 = 0, lastIndex: UInt8 = 0
            for y in 0 ..< height {
                let to = (originY + y) * atlasW + originX
                for x in 0 ..< width {
                    let color = canvas[from + x]
                    if color & 0xFF == 0 { continue }
                    if color != lastColor {
                        lastColor = color
                        lastIndex = table.index(of: color)
                    }
                    if x < fw, y < fh { indices[to + x] = lastIndex }
                }
                from += width
            }
            frameIndex += 1
        }
        guard table.count <= LoomPixelArt.maxColors else {
            throw LoomAsepriteError("aseprite sprite has \(table.count) colours, limit \(LoomPixelArt.maxColors) — flatten the art or reduce the palette")
        }
        let sortedColors = table.colors.sorted()
        var sortedIndices = [UInt8](repeating: 0, count: 256)
        for (i, color) in table.colors.enumerated() {
            sortedIndices[i + 1] = UInt8((sortedColors.firstIndex(of: color) ?? -1) + 1)
        }
        for i in indices.indices where indices[i] != 0 { indices[i] = sortedIndices[Int(indices[i])] }
        let art = LoomPixelArt(width: atlasW, height: atlasH, palette: [0] + sortedColors, indices: indices)
        let clips = try makeClips(durations: frames.map(\.duration))
        let sheet = LoomSpriteSheet(image: named, frameWidth: fw, frameHeight: fh, columns: columns, margin: margin, spacing: spacing, clips: clips)
        return LoomAsepriteSpriteBuild(sheet: sheet, art: art)
    }

    private func makeClips(durations: [Int]) throws -> [LoomSpriteClip] {
        var clips: [LoomSpriteClip] = []
        var used = Set<String>()
        for tag in tags {
            let sequence = tag.playedFrames(limit: LoomSpriteSheet.maxFramesPerClip)
            guard sequence.count <= LoomSpriteSheet.maxFramesPerClip else {
                throw LoomAsepriteError("aseprite tag \(tag.name) needs \(sequence.count) frames, limit \(LoomSpriteSheet.maxFramesPerClip)")
            }
            var name = tag.name.isEmpty ? "clip\(clips.count)" : tag.name
            if used.contains(name) {
                var counter = 2
                while used.contains("\(name)\(counter)") { counter += 1 }
                name = "\(name)\(counter)"
            }
            used.insert(name)
            clips.append(LoomSpriteClip(name: name, frames: sequence, fps: Self.fps(durations[tag.from ... tag.to]), holds: Self.holds(sequence, durations), loop: tag.repeatCount == 0))
        }
        if clips.isEmpty {
            let played = durations.prefix(LoomSpriteSheet.maxFramesPerClip)
            let sequence = played.indices.map(Int32.init)
            clips = [LoomSpriteClip(name: "default", frames: sequence, fps: played.count > 1 ? Self.fps(played) : 0, holds: Self.holds(sequence, Array(played)))]
        }
        return clips
    }

    private static func holds(_ frames: [Int32], _ durations: [Int]) -> [Double] {
        let seconds = frames.map { frame -> Double in
            let index = Int(frame)
            return Double(max(1, durations.indices.contains(index) ? durations[index] : 100)) / 1000
        }
        return seconds.count > 1 && seconds.contains { $0 != seconds[0] } ? seconds : []
    }

    private static func fps(_ durations: ArraySlice<Int>) -> Float {
        let average = durations.isEmpty ? 0 : durations.reduce(0, +) / durations.count
        return min(max(average > 0 ? 1000.0 / Float(average) : 10, 0), 240)
    }
}

extension LoomAsepriteDocument.Tag {
    func playedFrames(limit: Int) -> [Int32] {
        let forward = (from ... to).map(Int32.init), backward = Array(forward.reversed())
        let turns = direction == .pingPong || direction == .pingPongReverse
        let first = direction == .forward || direction == .pingPong ? forward : backward
        let second = turns ? Array(first.reversed()) : first
        if repeatCount == 0 { return turns ? first + second.dropFirst().dropLast() : first }
        let shared = turns && first.count > 1 ? 1 : 0
        var frames = first, pass = 1
        while pass < repeatCount, frames.count + first.count - shared <= limit {
            frames += (pass % 2 == 1 ? second : first).dropFirst(shared)
            pass += 1
        }
        return frames
    }
}
