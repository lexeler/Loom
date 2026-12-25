import Foundation
import LoomCore

extension TextBox {
    var supportsPieces: Bool { key.host == nil && spoilers.isEmpty && emojis.isEmpty && images.isEmpty && backgrounds.isEmpty && quotes.isEmpty }

    func snapshot() -> TextBox {
        let copy = piece(TextPieceRange(from: 0, to: 0))
        copy.piece = piece
        copy.pieceSource = pieceSource
        copy.backgrounds = backgrounds
        copy.quotes = quotes
        copy.inkRanges = inkRanges
        copy.legacyStrikes = legacyStrikes
        return copy
    }

    func pieceDevice(_ position: CGFloat, x: CGFloat, in ctx: CGContext) -> CGFloat {
        guard abs(x) < TextPieceSlab.edge else { return position }
        let d = ctx.convertToDeviceSpace(CGPoint(x: position, y: 0))
        return ctx.convertToUserSpace(CGPoint(x: d.x.rounded(), y: d.y)).x
    }

    func drawPiece(_ range: TextPieceRange, recolored: Bool, color: CGColor, in ctx: CGContext) {
        for (line, o) in zip(lines, origins) {
            for run in line.glyphRuns {
                let slabs = run.isRightToLeft ? range.slabs(of: run) : nil
                let parts = slabs == nil ? range.parts(of: run) : []
                guard !(slabs?.isEmpty ?? parts.isEmpty) else { continue }
                if recolored {
                    let fill = runInk(run.attributes) ?? color
                    if fill.alpha == 0 { continue }
                    ctx.setFillColor(fill)
                }
                if let slabs {
                    for slab in slabs {
                        let minX = pieceDevice(o.x + slab.minX, x: o.x + slab.minX, in: ctx), maxX = pieceDevice(o.x + slab.maxX, x: o.x + slab.maxX, in: ctx)
                        guard maxX > minX else { continue }
                        ctx.saveGState()
                        ctx.clip(to: CGRect(x: minX, y: -TextPieceSlab.edge, width: maxX - minX, height: 2 * TextPieceSlab.edge))
                        run.draw(in: ctx, at: o)
                        ctx.restoreGState()
                    }
                    continue
                }
                for part in parts { run.draw(in: ctx, at: o, glyphs: part) }
            }
        }
        if recolored { ctx.setFillColor(color) }
    }

    func pieceInk(_ range: TextPieceRange) -> CGRect {
        var out = CGRect.null
        for (line, o) in zip(lines, origins) {
            for run in line.glyphRuns {
                let slabs = run.isRightToLeft ? range.slabs(of: run) : nil
                let parts = slabs == nil ? range.parts(of: run) : [run.glyphs.indices]
                guard !(slabs?.isEmpty ?? parts.isEmpty) else { continue }
                let ink = run.ink(of: parts)
                guard !ink.isNull else { continue }
                if let slabs {
                    for slab in slabs {
                        let minX = max(ink.minX, slab.minX) - 1, maxX = min(ink.maxX, slab.maxX) + 1
                        guard maxX > minX else { continue }
                        out = out.union(CGRect(x: o.x + minX, y: o.y - ink.maxY, width: maxX - minX, height: ink.height))
                    }
                } else {
                    out = out.union(CGRect(x: o.x + ink.minX, y: o.y - ink.maxY, width: ink.width, height: ink.height))
                }
            }
        }
        if underlined {
            for (line, o) in zip(lines, origins) {
                for underline in underlines(line) {
                    for slab in underline.slabs ?? [] {
                        let minX = max(underline.minX, slab.minX), maxX = min(underline.maxX, slab.maxX)
                        guard maxX > minX else { continue }
                        out = out.union(CGRect(x: o.x + minX, y: o.y + 1, width: maxX - minX, height: 1))
                    }
                }
            }
        }
        return out.isNull ? .zero : out
    }
}
