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
        let canvasW = width, canvasH = height
        let cellBytes = canvasW * canvasH * 4
        guard cellBytes * self.frames.count <= LoomAseprite.maxComposite else {
            throw LoomAsepriteError("aseprite frames composite to more than \(LoomAseprite.maxComposite >> 20) MB")
        }
        let shown = shownLayers()
        let drawn = self.frames.lazy.flatMap(\.cels).reduce(0) { total, cel in
            total + (shown[cel.layer] ? resolvedCel(cel, chain: 0).map { $0.width * $0.height } ?? 0 : 0)
        }
        guard drawn <= LoomAseprite.maxDrawn else { throw LoomAsepriteError("aseprite cels cover more than \(LoomAseprite.maxDrawn) pixels in total") }
        var frames: [LoomAsepriteCompositedFrame] = []
        frames.reserveCapacity(self.frames.count)
        for frame in self.frames {
            var canvas = [UInt8](repeating: 0, count: cellBytes)
            let ordered = frame.cels.sorted { a, b in
                let ka = a.layer + a.zIndex, kb = b.layer + b.zIndex
                return ka < kb || (ka == kb && a.zIndex < b.zIndex)
            }
            for cel in ordered {
                guard shown[cel.layer], let source = resolvedCel(cel, chain: 0) else { continue }
                guard layers[cel.layer].blendMode == 0 else {
                    throw LoomAsepriteError("aseprite layer \(layers[cel.layer].name) has a blend mode other than Normal, merge it down first")
                }
                guard let rgba = try decodeRGBA(source) else { continue }
                blend(rgba: rgba, cel: cel, width: source.width, height: source.height, into: &canvas, canvasWidth: canvasW, canvasHeight: canvasH)
            }
            frames.append(LoomAsepriteCompositedFrame(duration: frame.duration, width: canvasW, height: canvasH, pixels: canvas))
        }
        return frames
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

    private func decodeRGBA(_ cel: LoomAsepriteDocument.Cel) throws -> [UInt8]? {
        let count = cel.width * cel.height
        var out = [UInt8](repeating: 0, count: count * 4)
        switch depth {
        case 32:
            for i in 0 ..< count * 4 { out[i] = cel.pixels[i] }
        case 16:
            for i in 0 ..< count {
                let gray = cel.pixels[i * 2], alpha = cel.pixels[i * 2 + 1]
                out[i * 4] = gray; out[i * 4 + 1] = gray; out[i * 4 + 2] = gray; out[i * 4 + 3] = alpha
            }
        case 8:
            guard !palette.isEmpty else { throw LoomAsepriteError("aseprite indexed sprite is missing its palette chunk") }
            let transparent = layers[cel.layer].isBackground ? nil : transparentIndex
            for i in 0 ..< count {
                let index = Int(cel.pixels[i])
                guard index < palette.count, index != transparent else { continue }
                let a = UInt8(palette[index] & 0xFF)
                guard a > 0 else { continue }
                out[i * 4] = UInt8((palette[index] >> 24) & 0xFF)
                out[i * 4 + 1] = UInt8((palette[index] >> 16) & 0xFF)
                out[i * 4 + 2] = UInt8((palette[index] >> 8) & 0xFF)
                out[i * 4 + 3] = a
            }
        default:
            return nil
        }
        return out
    }

    private func blend(rgba: [UInt8], cel: LoomAsepriteDocument.Cel, width: Int, height: Int, into canvas: inout [UInt8], canvasWidth: Int, canvasHeight: Int) {
        let opacity = Float(cel.opacity) / 255.0 * Float(layers[cel.layer].opacity) / 255.0
        let celWidth = width, celHeight = height
        for j in 0 ..< celHeight {
            let cy = cel.y + j
            guard cy >= 0, cy < canvasHeight else { continue }
            for i in 0 ..< celWidth {
                let cx = cel.x + i
                guard cx >= 0, cx < canvasWidth else { continue }
                let si = (j * celWidth + i) * 4
                let alpha = Float(rgba[si + 3])
                guard alpha > 0 else { continue }
                let srcAlpha = alpha * opacity / 255.0
                let di = (cy * canvasWidth + cx) * 4
                let dstAlpha = Float(canvas[di + 3]) / 255.0
                let outAlpha = srcAlpha + dstAlpha * (1 - srcAlpha)
                guard outAlpha > 0 else { continue }
                for c in 0 ..< 3 {
                    let s = Float(rgba[si + c]), d = Float(canvas[di + c])
                    canvas[di + c] = UInt8((s * srcAlpha + d * dstAlpha * (1 - srcAlpha)) / outAlpha + 0.5)
                }
                canvas[di + 3] = UInt8(outAlpha * 255.0 + 0.5)
            }
        }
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

        let composited = try compositedFrames()
        var colors = Set<UInt32>()
        for frame in composited {
            var i = 0
            while i < frame.pixels.count {
                if frame.pixels[i + 3] != 0 {
                    colors.insert((UInt32(frame.pixels[i]) << 24) | (UInt32(frame.pixels[i + 1]) << 16) | (UInt32(frame.pixels[i + 2]) << 8) | UInt32(frame.pixels[i + 3]))
                }
                i += 4
            }
        }
        let sortedColors = colors.sorted()
        guard sortedColors.count <= LoomPixelArt.maxColors else {
            throw LoomAsepriteError("aseprite sprite has \(sortedColors.count) colours, limit \(LoomPixelArt.maxColors) — flatten the art or reduce the palette")
        }
        var paletteIndex: [UInt32: UInt8] = [:]
        for (i, color) in sortedColors.enumerated() { paletteIndex[color] = UInt8(i + 1) }

        var indices = [UInt8](repeating: 0, count: atlasW * atlasH)
        for (f, frame) in composited.enumerated() {
            let col = f % columns, row = f / columns
            let originX = margin + col * (fw + spacing)
            let originY = margin + row * (fh + spacing)
            for j in 0 ..< min(fh, frame.height) {
                for i in 0 ..< min(fw, frame.width) {
                    let si = (j * frame.width + i) * 4
                    let alpha = frame.pixels[si + 3]
                    guard alpha > 0 else { continue }
                    let color = (UInt32(frame.pixels[si]) << 24) | (UInt32(frame.pixels[si + 1]) << 16) | (UInt32(frame.pixels[si + 2]) << 8) | UInt32(alpha)
                    indices[(originY + j) * atlasW + (originX + i)] = paletteIndex[color] ?? 0
                }
            }
        }
        let art = LoomPixelArt(width: atlasW, height: atlasH, palette: [0] + sortedColors, indices: indices)
        let clips = try makeClips(durations: composited.map(\.duration))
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
