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

private struct DirtyRect {
    var minX = Int.max
    var minY = Int.max
    var maxX = 0
    var maxY = 0

    @inline(__always)
    var isEmpty: Bool { minX >= maxX || minY >= maxY }

    @inline(__always)
    mutating func include(minX x0: Int, minY y0: Int, maxX x1: Int, maxY y1: Int) {
        if x0 >= x1 || y0 >= y1 { return }
        if x0 < minX { minX = x0 }
        if y0 < minY { minY = y0 }
        if x1 > maxX { maxX = x1 }
        if y1 > maxY { maxY = y1 }
    }

    @inline(__always)
    mutating func include(_ other: DirtyRect) {
        if !other.isEmpty { include(minX: other.minX, minY: other.minY, maxX: other.maxX, maxY: other.maxY) }
    }
}

private struct ResolvedCel {
    let cel: LoomAsepriteDocument.Cel
    let source: LoomAsepriteDocument.Cel
}

private struct CelResolver {
    private let frames: [LoomAsepriteDocument.Frame]
    private let layerCount: Int
    private let table: [Int32]

    init(_ frames: [LoomAsepriteDocument.Frame], layerCount: Int) {
        self.frames = frames
        self.layerCount = layerCount
        var hasLinked = false
        for frame in frames where !hasLinked {
            for cel in frame.cels {
                if case .linked = cel.kind {
                    hasLinked = true
                    break
                }
            }
        }
        if hasLinked, layerCount > 0, frames.count * layerCount <= 1 << 18 {
            var map = [Int32](repeating: -1, count: frames.count * layerCount)
            for (fi, frame) in frames.enumerated() {
                let rowBase = fi * layerCount
                for (ci, cel) in frame.cels.enumerated() where cel.layer >= 0 && cel.layer < layerCount {
                    if map[rowBase + cel.layer] < 0 { map[rowBase + cel.layer] = Int32(ci) }
                }
            }
            table = map
        } else {
            table = []
        }
    }

    @inline(__always)
    func resolve(_ cel: LoomAsepriteDocument.Cel) -> LoomAsepriteDocument.Cel? {
        guard case .linked = cel.kind else { return cel }
        return resolveLinked(cel)
    }

    private func resolveLinked(_ start: LoomAsepriteDocument.Cel) -> LoomAsepriteDocument.Cel? {
        var current = start
        var steps = 0
        let limit = frames.count + 1
        while case let .linked(frame) = current.kind {
            guard steps < limit, frame >= 0, frame < frames.count else { return nil }
            let next: LoomAsepriteDocument.Cel?
            if !table.isEmpty, current.layer >= 0, current.layer < layerCount {
                let idx = Int(table[frame * layerCount + current.layer])
                next = idx >= 0 ? frames[frame].cels[idx] : nil
            } else {
                next = frames[frame].cels.first(where: { $0.layer == current.layer })
            }
            guard let found = next else { return nil }
            current = found
            steps += 1
        }
        return current
    }
}

private protocol PixelSource {
    func color(at index: Int) -> UInt32
}

private struct RGBAPixels: PixelSource {
    let bytes: [UInt8]

    @inline(__always)
    func color(at index: Int) -> UInt32 {
        let from = index * 4, alpha = bytes[from + 3]
        return alpha == 0 ? 0 : UInt32(bytes[from]) << 24 | UInt32(bytes[from + 1]) << 16 | UInt32(bytes[from + 2]) << 8 | UInt32(alpha)
    }
}

private struct GrayPixels: PixelSource {
    let bytes: [UInt8]

    @inline(__always)
    func color(at index: Int) -> UInt32 {
        let alpha = bytes[index * 2 + 1]
        return alpha == 0 ? 0 : UInt32(bytes[index * 2]) &* 0x0101_0100 | UInt32(alpha)
    }
}

private struct IndexedPixels: PixelSource {
    let indices: [UInt8]
    let colors: [UInt32]

    @inline(__always)
    func color(at index: Int) -> UInt32 { colors[Int(indices[index])] }
}

private struct PicturePixels: PixelSource {
    let colors: [UInt32]

    @inline(__always)
    func color(at index: Int) -> UInt32 { colors[index] }
}

private struct BlendArea {
    let columns: Int
    let rows: Int
    let from: Int
    let fromStride: Int
    let to: Int
    let toStride: Int
}

private func blendRows<Source: PixelSource, Mixer: BlendMixer>(_ source: Source, _ area: BlendArea, opacity: Float, mixer: Mixer.Type, into canvas: inout [UInt32]) {
    let quads = area.columns >> 2
    for row in 0 ..< area.rows {
        let from = area.from + row * area.fromStride, to = area.to + row * area.toStride
        for quad in 0 ..< quads {
            let i = from + (quad << 2), o = to + (quad << 2)
            let c0 = source.color(at: i), c1 = source.color(at: i + 1), c2 = source.color(at: i + 2), c3 = source.color(at: i + 3)
            if c0 | c1 | c2 | c3 == 0 { continue }
            let p0 = canvas[o], p1 = canvas[o + 1], p2 = canvas[o + 2], p3 = canvas[o + 3]
            if opacity == 1, p0 | p1 | p2 | p3 == 0 || Mixer.isNormal && c0 & c1 & c2 & c3 & 0xFF == 0xFF {
                canvas[o] = c0
                canvas[o + 1] = c1
                canvas[o + 2] = c2
                canvas[o + 3] = c3
                continue
            }
            let result = blend(SIMD4(c0, c1, c2, c3), over: SIMD4(p0, p1, p2, p3), opacity: opacity, mixer: mixer)
            canvas[o] = result[0]
            canvas[o + 1] = result[1]
            canvas[o + 2] = result[2]
            canvas[o + 3] = result[3]
        }
        for column in quads << 2 ..< area.columns {
            canvas[to + column] = blendOne(source.color(at: from + column), over: canvas[to + column], opacity: opacity, mixer: mixer)
        }
    }
}

@inline(never)
private func blendOne<Mixer: BlendMixer>(_ color: UInt32, over pixel: UInt32, opacity: Float, mixer: Mixer.Type) -> UInt32 {
    blend(SIMD4(color, 0, 0, 0), over: SIMD4(pixel, 0, 0, 0), opacity: opacity, mixer: mixer)[0]
}

private func blend<Source: PixelSource>(_ source: Source, _ area: BlendArea, opacity: Float, mode: LoomAsepriteBlendMode, into canvas: inout [UInt32]) {
    switch mode {
    case .normal: blendRows(source, area, opacity: opacity, mixer: NormalMix.self, into: &canvas)
    case .multiply: blendRows(source, area, opacity: opacity, mixer: MultiplyMix.self, into: &canvas)
    case .screen: blendRows(source, area, opacity: opacity, mixer: ScreenMix.self, into: &canvas)
    case .overlay: blendRows(source, area, opacity: opacity, mixer: OverlayMix.self, into: &canvas)
    case .darken: blendRows(source, area, opacity: opacity, mixer: DarkenMix.self, into: &canvas)
    case .lighten: blendRows(source, area, opacity: opacity, mixer: LightenMix.self, into: &canvas)
    case .colorDodge: blendRows(source, area, opacity: opacity, mixer: ColorDodgeMix.self, into: &canvas)
    case .colorBurn: blendRows(source, area, opacity: opacity, mixer: ColorBurnMix.self, into: &canvas)
    case .hardLight: blendRows(source, area, opacity: opacity, mixer: HardLightMix.self, into: &canvas)
    case .softLight: blendRows(source, area, opacity: opacity, mixer: SoftLightMix.self, into: &canvas)
    case .difference: blendRows(source, area, opacity: opacity, mixer: DifferenceMix.self, into: &canvas)
    case .exclusion: blendRows(source, area, opacity: opacity, mixer: ExclusionMix.self, into: &canvas)
    case .hue: blendRows(source, area, opacity: opacity, mixer: HueMix.self, into: &canvas)
    case .saturation: blendRows(source, area, opacity: opacity, mixer: SaturationMix.self, into: &canvas)
    case .color: blendRows(source, area, opacity: opacity, mixer: ColorMix.self, into: &canvas)
    case .luminosity: blendRows(source, area, opacity: opacity, mixer: LuminosityMix.self, into: &canvas)
    case .addition: blendRows(source, area, opacity: opacity, mixer: AdditionMix.self, into: &canvas)
    case .subtract: blendRows(source, area, opacity: opacity, mixer: SubtractMix.self, into: &canvas)
    case .divide: blendRows(source, area, opacity: opacity, mixer: DivideMix.self, into: &canvas)
    }
}

@inline(__always)
private func packSpriteFrame(
    _ canvas: [UInt32],
    w: Int,
    dirty: DirtyRect,
    originX: Int,
    originY: Int,
    atlasW: Int,
    fw: Int,
    fh: Int,
    table: inout ColorTable,
    indices: inout [UInt8]
) {
    guard !dirty.isEmpty else { return }
    let x0 = dirty.minX, x1 = dirty.maxX
    let y0 = dirty.minY, y1 = dirty.maxY
    var lastColor: UInt32 = 0, lastIndex: UInt8 = 0
    if x1 <= fw && y1 <= fh {
        for y in y0 ..< y1 {
            let rowBase = y * w
            let toBase = (originY + y) * atlasW + originX
            for x in x0 ..< x1 {
                let color = canvas[rowBase + x]
                if (color & 0xFF) != 0 {
                    if color != lastColor {
                        lastColor = color
                        lastIndex = table.index(of: color)
                    }
                    indices[toBase + x] = lastIndex
                }
            }
        }
    } else {
        for y in y0 ..< y1 {
            let rowBase = y * w
            let toBase = (originY + y) * atlasW + originX
            let inY = y < fh
            for x in x0 ..< x1 {
                let color = canvas[rowBase + x]
                if (color & 0xFF) == 0 { continue }
                if color != lastColor {
                    lastColor = color
                    lastIndex = table.index(of: color)
                }
                if inY && x < fw { indices[toBase + x] = lastIndex }
            }
        }
    }
}

extension LoomAsepriteDocument {
    public func compositedFrames() throws -> [LoomAsepriteCompositedFrame] {
        var composited: [LoomAsepriteCompositedFrame] = []
        composited.reserveCapacity(frames.count)
        let w = width
        try composeFrames { frame, canvas, dirty in
            var pixels = [UInt8](repeating: 0, count: canvas.count * 4)
            if !dirty.isEmpty {
                let x0 = dirty.minX, x1 = dirty.maxX
                let y0 = dirty.minY, y1 = dirty.maxY
                guard y0 >= 0, y1 <= height, x0 >= 0, x1 <= w, canvas.count >= y1 * w, pixels.count >= y1 * w * 4 else { return }
                for y in y0 ..< y1 {
                    let rowBase = y * w
                    for x in x0 ..< x1 {
                        let color = canvas[rowBase + x]
                        let dst = (rowBase + x) * 4
                        pixels[dst] = UInt8(truncatingIfNeeded: color >> 24)
                        pixels[dst + 1] = UInt8(truncatingIfNeeded: color >> 16)
                        pixels[dst + 2] = UInt8(truncatingIfNeeded: color >> 8)
                        pixels[dst + 3] = UInt8(truncatingIfNeeded: color)
                    }
                }
            }
            composited.append(LoomAsepriteCompositedFrame(duration: frame.duration, width: width, height: height, pixels: pixels))
        }
        return composited
    }

    private func composeFrames(_ body: (Frame, [UInt32], DirtyRect) -> Void) throws {
        let cells = width * height
        guard cells * 4 * frames.count <= LoomAseprite.maxComposite else {
            throw LoomAsepriteError("aseprite frames composite to more than \(LoomAseprite.maxComposite >> 20) MB")
        }
        let tree = LayerTree(self)
        let resolver = CelResolver(frames, layerCount: layers.count)
        var resolvedPerFrame = [[ResolvedCel]]()
        resolvedPerFrame.reserveCapacity(frames.count)
        var totalDrawn = 0
        var isCounted = [Bool](repeating: false, count: layers.count)
        var countedLayers: [Int] = []
        for frame in frames {
            var frameResolved: [ResolvedCel] = []
            frameResolved.reserveCapacity(frame.cels.count)
            for cel in frame.cels where tree.isShown[cel.layer] {
                guard let source = resolver.resolve(cel) else { continue }
                frameResolved.append(ResolvedCel(cel: cel, source: source))
                totalDrawn += source.width * source.height
                var group = tree.group[cel.layer]
                while let layer = group, !isCounted[layer] {
                    isCounted[layer] = true
                    countedLayers.append(layer)
                    if tree.needsPicture[layer] { totalDrawn += cells }
                    group = tree.group[layer]
                }
            }
            for layer in countedLayers { isCounted[layer] = false }
            countedLayers.removeAll(keepingCapacity: true)
            resolvedPerFrame.append(frameResolved)
        }
        guard totalDrawn <= LoomAseprite.maxDrawn else {
            throw LoomAsepriteError("aseprite cels cover more than \(LoomAseprite.maxDrawn) pixels in total")
        }
        let palettes = (clear: indexedColors(clearing: transparentIndex), background: indexedColors(clearing: nil))

        var canvas = [UInt32](repeating: 0, count: cells)
        var celsByLayer = [[ResolvedCel]](repeating: [], count: layers.count)
        var touchedLayers: [Int] = []
        var groupBuffers: [[UInt32]] = []
        var previousDirty = DirtyRect()

        for frameIndex in frames.indices {
            if !previousDirty.isEmpty {
                clearDirty(&canvas, dirty: previousDirty)
            }
            for layer in touchedLayers { celsByLayer[layer].removeAll(keepingCapacity: true) }
            touchedLayers.removeAll(keepingCapacity: true)
            for resolved in resolvedPerFrame[frameIndex] {
                let layer = resolved.cel.layer
                if celsByLayer[layer].isEmpty { touchedLayers.append(layer) }
                celsByLayer[layer].append(resolved)
            }
            var dirty = DirtyRect()
            try compose(tree.top, of: tree, cels: celsByLayer, palettes: palettes, depth: 0, groupBuffers: &groupBuffers, into: &canvas, dirty: &dirty)
            previousDirty = dirty
            body(frames[frameIndex], canvas, dirty)
        }
    }

    @inline(__always)
    private func clearDirty(_ buffer: inout [UInt32], dirty: DirtyRect) {
        let w = width, x0 = dirty.minX, x1 = dirty.maxX
        let y0 = dirty.minY, y1 = dirty.maxY
        guard y0 >= 0, y1 <= height, x0 >= 0, x1 <= w, buffer.count >= y1 * w else { return }
        for y in y0 ..< y1 {
            let rowBase = y * w
            for x in x0 ..< x1 {
                buffer[rowBase + x] = 0
            }
        }
    }

    private func compose(
        _ siblings: [Int],
        of tree: LayerTree,
        cels: [[ResolvedCel]],
        palettes: (clear: [UInt32], background: [UInt32]),
        depth groupDepth: Int,
        groupBuffers: inout [[UInt32]],
        into canvas: inout [UInt32],
        dirty: inout DirtyRect
    ) throws {
        var items: [(order: Int, zIndex: Int, layer: Int, resolved: ResolvedCel?)] = []
        items.reserveCapacity(siblings.count)
        var needsSort = false
        for (order, layer) in siblings.enumerated() {
            if tree.children[layer].isEmpty {
                for resolved in cels[layer] {
                    let z = resolved.cel.zIndex
                    if z != 0 { needsSort = true }
                    items.append((order + z, z, layer, resolved))
                }
            } else if tree.isShown[layer] {
                items.append((order, 0, layer, nil))
            }
        }
        if needsSort {
            items.sort { $0.order < $1.order || ($0.order == $1.order && $0.zIndex < $1.zIndex) }
        }
        for item in items {
            let layer = layers[item.layer]
            guard item.resolved != nil || tree.draws(item.layer, cels) else { continue }
            guard let mode = LoomAsepriteBlendMode(rawValue: layer.blendMode, isGray: depth == 16) else {
                throw LoomAsepriteError("aseprite layer \(layer.name) has blend mode \(layer.blendMode), which this reader doesn't know")
            }
            if let resolved = item.resolved {
                guard depth != 8 || !palette.isEmpty else {
                    throw LoomAsepriteError("aseprite indexed sprite is missing its palette chunk")
                }
                let colors = layer.isBackground ? palettes.background : palettes.clear
                draw(resolved.source, placedAs: resolved.cel, colors: colors, mode: mode, into: &canvas, dirty: &dirty)
            } else if !tree.needsPicture[item.layer] {
                try compose(tree.children[item.layer], of: tree, cels: cels, palettes: palettes, depth: groupDepth, groupBuffers: &groupBuffers, into: &canvas, dirty: &dirty)
            } else {
                if groupBuffers.count <= groupDepth {
                    groupBuffers.append([UInt32](repeating: 0, count: width * height))
                }
                var picture = [UInt32]()
                swap(&picture, &groupBuffers[groupDepth])
                var groupDirty = DirtyRect()
                try compose(tree.children[item.layer], of: tree, cels: cels, palettes: palettes, depth: groupDepth + 1, groupBuffers: &groupBuffers, into: &picture, dirty: &groupDirty)
                if !groupDirty.isEmpty {
                    let from = groupDirty.minY * width + groupDirty.minX
                    let area = BlendArea(columns: groupDirty.maxX - groupDirty.minX, rows: groupDirty.maxY - groupDirty.minY, from: from, fromStride: width, to: from, toStride: width)
                    blend(PicturePixels(colors: picture), area, opacity: Float(layer.opacity) / 255.0, mode: mode, into: &canvas)
                    dirty.include(groupDirty)
                    clearDirty(&picture, dirty: groupDirty)
                }
                swap(&picture, &groupBuffers[groupDepth])
            }
        }
    }

    private func draw(_ source: Cel, placedAs cel: Cel, colors: [UInt32], mode: LoomAsepriteBlendMode, into canvas: inout [UInt32], dirty: inout DirtyRect) {
        let left = max(0, -cel.x), right = min(source.width, width - cel.x)
        let top = max(0, -cel.y), bottom = min(source.height, height - cel.y)
        guard left < right, top < bottom else { return }
        dirty.include(minX: cel.x + left, minY: cel.y + top, maxX: cel.x + right, maxY: cel.y + bottom)
        let area = BlendArea(columns: right - left, rows: bottom - top, from: top * source.width + left, fromStride: source.width, to: (cel.y + top) * width + cel.x + left, toStride: width)
        let opacity = Float(cel.opacity) / 255.0 * Float(layers[cel.layer].opacity) / 255.0
        switch depth {
        case 32: blend(RGBAPixels(bytes: source.pixels), area, opacity: opacity, mode: mode, into: &canvas)
        case 16: blend(GrayPixels(bytes: source.pixels), area, opacity: opacity, mode: mode, into: &canvas)
        case 8: blend(IndexedPixels(indices: source.pixels, colors: colors), area, opacity: opacity, mode: mode, into: &canvas)
        default: return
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

    func draws(_ layer: Int, _ cels: [[ResolvedCel]]) -> Bool {
        !cels[layer].isEmpty || children[layer].contains { draws($0, cels) }
    }
}

private struct ColorTable {
    private static let slotMask = 255
    private var slotColors = [UInt32](repeating: 0, count: 256)
    private var slotIndices = [UInt8](repeating: 0, count: 256)
    private var overflow = Set<UInt32>()
    private(set) var colors: [UInt32] = []

    var count: Int { colors.count + overflow.count }

    @inline(__always)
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
            slot = (slot &+ 1) & Self.slotMask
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
        let w = width
        try composeFrames { _, canvas, dirty in
            let originX = margin + frameIndex % columns * (fw + spacing)
            let originY = margin + frameIndex / columns * (fh + spacing)
            packSpriteFrame(canvas, w: w, dirty: dirty, originX: originX, originY: originY, atlasW: atlasW, fw: fw, fh: fh, table: &table, indices: &indices)
            frameIndex += 1
        }
        guard table.count <= LoomPixelArt.maxColors else {
            throw LoomAsepriteError("aseprite sprite has \(table.count) colours, limit \(LoomPixelArt.maxColors) — flatten the art or reduce the palette")
        }
        let ordered = table.colors.enumerated().sorted { $0.element < $1.element }
        var sortedColors: [UInt32] = []
        sortedColors.reserveCapacity(ordered.count)
        var sortedIndices = [UInt8](repeating: 0, count: 256)
        var needsRemap = false
        for (newIndex, pair) in ordered.enumerated() {
            sortedColors.append(pair.element)
            let mapped = UInt8(newIndex + 1)
            sortedIndices[pair.offset + 1] = mapped
            if pair.offset != newIndex { needsRemap = true }
        }
        if needsRemap {
            for i in indices.indices {
                let idx = indices[i]
                if idx != 0 { indices[i] = sortedIndices[Int(idx)] }
            }
        }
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
