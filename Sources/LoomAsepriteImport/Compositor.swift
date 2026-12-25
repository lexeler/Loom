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
        let shown = shownLayers()
        let drawn = frames.lazy.flatMap(\.cels).reduce(0) { total, cel in
            total + (shown[cel.layer] ? resolvedCel(cel, chain: 0).map { $0.width * $0.height } ?? 0 : 0)
        }
        guard drawn <= LoomAseprite.maxDrawn else { throw LoomAsepriteError("aseprite cels cover more than \(LoomAseprite.maxDrawn) pixels in total") }
        let colors = indexedColors(clearing: transparentIndex), backgroundColors = indexedColors(clearing: nil)
        for frame in frames {
            var canvas = [UInt32](repeating: 0, count: cells)
            let ordered = frame.cels.sorted { a, b in
                let ka = a.layer + a.zIndex, kb = b.layer + b.zIndex
                return ka < kb || (ka == kb && a.zIndex < b.zIndex)
            }
            for cel in ordered {
                guard shown[cel.layer], let source = resolvedCel(cel, chain: 0) else { continue }
                guard layers[cel.layer].blendMode == 0 else {
                    throw LoomAsepriteError("aseprite layer \(layers[cel.layer].name) has a blend mode other than Normal, merge it down first")
                }
                guard depth != 8 || !palette.isEmpty else { throw LoomAsepriteError("aseprite indexed sprite is missing its palette chunk") }
                draw(source, placedAs: cel, colors: layers[cel.layer].isBackground ? backgroundColors : colors, into: &canvas)
            }
            body(frame, canvas)
        }
    }

    private func shownLayers() -> [Bool] {
        var parents: [Bool] = []
        return layers.map { layer in
            parents.removeLast(max(0, parents.count - layer.childLevel))
            let isShown = layer.visible && !parents.contains(false)
            parents.append(isShown)
            return isShown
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

    private func draw(_ source: Cel, placedAs cel: Cel, colors: [UInt32], into canvas: inout [UInt32]) {
        let columns = max(0, -cel.x) ..< max(0, -cel.x, min(source.width, width - cel.x))
        let rows = max(0, -cel.y) ..< max(0, -cel.y, min(source.height, height - cel.y))
        let opacity = Float(cel.opacity) / 255.0 * Float(layers[cel.layer].opacity) / 255.0
        var blender = Blender(opacity: opacity)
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

private struct Blender {
    private let opacity: Float
    private let isOpaque: Bool
    private var source: UInt32 = 0
    private var backdrop: UInt32 = 0
    private var blended: UInt32 = 0

    init(opacity: Float) {
        self.opacity = opacity
        isOpaque = opacity == 1
    }

    @inline(__always)
    mutating func draw(_ color: UInt32, over pixel: UInt32) -> UInt32 {
        if isOpaque, color & 0xFF == 0xFF || pixel & 0xFF == 0 { return color }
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
        for shift in [UInt32(8), 16, 24] {
            let s = Float((color >> shift) & 0xFF), d = Float((pixel >> shift) & 0xFF)
            result |= UInt32((s * sourceAlpha + d * backdropAlpha * (1 - sourceAlpha)) / alpha + 0.5) << shift
        }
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
            var sequence: [Int32] = []
            switch tag.direction {
            case .forward:
                sequence = Array(tag.from ... tag.to).map(Int32.init)
            case .reverse:
                sequence = Array((tag.from ... tag.to).reversed()).map(Int32.init)
            case .pingPong:
                sequence = Array(tag.from ... tag.to).map(Int32.init)
                if tag.to > tag.from { sequence += Array((tag.from + 1 ..< tag.to).reversed()).map(Int32.init) }
            case .pingPongReverse:
                sequence = Array((tag.from ... tag.to).reversed()).map(Int32.init)
                if tag.to > tag.from { sequence += Array(tag.from + 1 ..< tag.to).map(Int32.init) }
            }
            if tag.repeatCount > 1 {
                let repeats = max(1, LoomSpriteSheet.maxFramesPerClip / max(1, sequence.count))
                sequence = Array(repeating: sequence, count: min(tag.repeatCount, repeats)).flatMap { $0 }
            }
            if sequence.isEmpty { sequence = [Int32(tag.from)] }
            guard sequence.count <= LoomSpriteSheet.maxFramesPerClip else {
                throw LoomAsepriteError("aseprite tag \(tag.name) needs \(sequence.count) frames, limit \(LoomSpriteSheet.maxFramesPerClip)")
            }
            let range = tag.from ... tag.to
            let sum = range.reduce(0) { $0 + (durations.indices.contains($1) ? durations[$1] : 0) }
            let average = range.isEmpty ? 0 : sum / range.count
            let fps = min(max(average > 0 ? 1000.0 / Float(average) : 10, 0), 240)
            var name = tag.name.isEmpty ? "clip\(clips.count)" : tag.name
            if used.contains(name) {
                var counter = 2
                while used.contains("\(name)\(counter)") { counter += 1 }
                name = "\(name)\(counter)"
            }
            used.insert(name)
            clips.append(LoomSpriteClip(name: name, frames: sequence, fps: fps))
        }
        if clips.isEmpty { clips = [LoomSpriteClip(name: "default", frames: [0], fps: 0)] }
        return clips
    }
}
