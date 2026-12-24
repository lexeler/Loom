import Foundation
import LoomSIMD

struct AsciiImage3D {
    let frame: AsciiInput3D
    let atlas: AsciiMasks3D
    let coarse: [AsciiCell3D]
    let fine: AsciiMasks3D?
    let detail: [AsciiCell3D]

    private struct Tile {
        let ink: F4
        let paper: F4
        let mask: Int
        let detail: Int
        let isPlain: Bool
    }

    private struct Place {
        let first: Int
        let second: Int
        let share: Float
        let edge: Float

        init(_ pixel: Int, cell: Int, count: Int, size: Int) {
            let at = Float(pixel) + 0.5, part = max(0, at / Float(cell) - 0.5), offset = at / Float(size) * 2 - 1
            first = Int(part)
            second = min(first + 1, count - 1)
            share = part - Float(first)
            edge = offset * offset
        }
    }

    private func quantize(_ color: F3) -> F3 {
        guard frame.config.levels >= 2 else { return color }
        let steps = Float(frame.config.levels - 1)
        func level(_ x: Float) -> Float { (x * steps).rounded() / steps }
        return F3(level(color.x), level(color.y), level(color.z))
    }

    @inline(__always)
    private static func bytes(_ color: F4) -> SIMD4<UInt32> {
        var shown = F4.zero.replacing(with: color, where: color .> 0)
        shown.replace(with: 1, where: shown .> 1)
        let whole = shown * 255 + 0x1p23
        return SIMD4(whole.x.bitPattern, whole.y.bitPattern, whole.z.bitPattern, 0)
    }

    private func plain(_ uv: SIMD2<Float>) -> F3 {
        let x = min(frame.width - 1, Int(uv.x * Float(frame.width)))
        let y = min(frame.height - 1, Int(uv.y * Float(frame.height)))
        let index = Int(frame.info[y * frame.width + x].z)
        return frame.sample(uv) * frame.sets[index].x
    }

    private func subcell(_ atlas: AsciiMasks3D, _ start: Int, x: Int, y: Int, col: Int, row: Int) -> F3 {
        let level = frame.fineLevel
        let w = max(1, frame.cellWidth / level), h = max(1, frame.cellHeight / level)
        let sx = min(x / w, (col + 1) * level - 1), sy = min(y / h, (row + 1) * level - 1)
        let cell = detail[start + (sy - row * level) * level + sx - col * level]
        let alpha = atlas.coverage(cell.glyph, min(x - sx * w, w - 1), min(y - sy * h, h - 1))
        return quantize(cell.paper) * (1 - alpha) + quantize(cell.ink) * alpha
    }

    private func tiles(_ row: Int, _ next: inout Int) -> [Tile] {
        let block = frame.fineLevel * frame.fineLevel, slot = atlas.slot, last = (frame.cellHeight - 1) * slot.x + frame.cellWidth
        return coarse[row * frame.cols..<(row + 1) * frame.cols].map { cell in
            let mask = cell.glyph * slot.x * slot.y, isDivided = cell.mode == 0.5
            let detail = isDivided && fine != nil && next + block <= self.detail.count ? next : -1
            if isDivided { next += block }
            return Tile(ink: F4(quantize(cell.ink), 0), paper: F4(quantize(cell.paper), 0), mask: mask + last <= atlas.alpha.count ? mask : -1, detail: detail, isPlain: cell.mode == 1)
        }
    }

    private func blend(_ row: Int, _ columns: [Place], into line: inout [F4]) {
        let papers = coarse[row * frame.cols..<(row + 1) * frame.cols].map { F4($0.paper, 0) }
        for x in line.indices {
            let column = columns[x]
            line[x] = papers[column.first] * (1 - column.share) + papers[column.second] * column.share
        }
    }

    func compose(width: Int, height: Int, pixels: inout [UInt8]) {
        let count = width * height * 4
        if pixels.count != count { pixels = [UInt8](repeating: 255, count: count) }
        let cw = frame.cellWidth, ch = frame.cellHeight
        let crisp = frame.config.crisp, isQuantized = frame.config.levels >= 2
        let grid = SIMD2(Float(frame.cols * cw), Float(frame.rows * ch))
        let vignette = frame.config.vignette * 0.225
        let columns = (0..<width).map { Place($0, cell: cw, count: frame.cols, size: width) }
        let masks = atlas.alpha, stride = atlas.slot.x
        var tiles: [Tile] = [], next = 0
        var upper = Array(repeating: F4.zero, count: crisp ? 0 : width), lower = upper, blended = -1
        for y in 0..<min(height, frame.rows * ch) {
            let row = y / ch, inside = y - row * ch, line = Place(y, cell: ch, count: frame.rows, size: height)
            if inside == 0 { tiles = self.tiles(row, &next) }
            if !crisp, line.first != blended {
                blended = line.first
                blend(line.first, columns, into: &upper)
                blend(line.second, columns, into: &lower)
            }
            let middleY = (Float(row * ch) + Float(ch) * 0.5) / Float(height) * 2 - 1
            for col in 0..<frame.cols {
                let x0 = col * cw, tile = tiles[col], masked = tile.mask + inside * stride - x0
                let middleX = (Float(x0) + Float(cw) * 0.5) / Float(width) * 2 - 1
                for x in x0..<min(x0 + cw, max(x0, width)) {
                    var color = tile.paper
                    if tile.isPlain {
                        color = F4(plain(SIMD2(Float(x) + 0.5, Float(y) + 0.5) / grid), 0)
                    } else if tile.detail >= 0, let fine {
                        color = F4(subcell(fine, tile.detail, x: x, y: y, col: col, row: row), 0)
                    } else {
                        let cover = tile.mask >= 0 ? masks[masked + x] : 0
                        if cover == 255 {
                            color = tile.ink
                        } else {
                            if !crisp {
                                color = upper[x] * (1 - line.share) + lower[x] * line.share
                                if isQuantized { color = F4(quantize(F3(color.x, color.y, color.z)), 0) }
                            }
                            if cover > 0 {
                                let alpha = Float(cover) / 255
                                color = color * (1 - alpha) + tile.ink * alpha
                            }
                        }
                    }
                    if vignette > 0 { color *= 1 - vignette * (crisp ? middleX * middleX + middleY * middleY : columns[x].edge + line.edge) }
                    let offset = (y * width + x) * 4, shown = Self.bytes(color)
                    pixels[offset] = UInt8(truncatingIfNeeded: shown.x)
                    pixels[offset + 1] = UInt8(truncatingIfNeeded: shown.y)
                    pixels[offset + 2] = UInt8(truncatingIfNeeded: shown.z)
                }
            }
        }
    }
}
