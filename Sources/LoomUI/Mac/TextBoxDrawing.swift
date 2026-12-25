import Foundation
import LoomCore

extension LoomGlyphInk {
    func bounds(_ line: LoomShapedLine, into b: inout Bounds) -> Bool {
        for run in line.glyphRuns where run.glyphCount > 0 {
            guard let font = run.font, !font.hasColorGlyphs else { return false }
            include(font: font, count: run.glyphCount, into: &b, read: run.read, boundsOf: font.bounds)
        }
        return true
    }
}

extension TextBox {
    var outset: CGSize {
        guard key.host == nil else { return TextLayer.outset }
        if let cached = Self.inkLock.withLock({ cachedOutset }) { return cached }
        let top = origins.first?.y ?? 0, below = size.height - (origins.last?.y ?? 0), room = TextLayer.outset.height
        let reaches = backgrounds.contains { $0.shape != .plain || $0.ascent + 1 > top + room || $0.descent + 1 > below + room }
        let figures = reaches ? backgroundFigures() : []
        let outset = LoomTextOutset.fitting(height: size.height, lines: zip(lines, origins).lazy.map { ($0.metrics, $1.y) }, figures: figures.map(\.figure))
        Self.inkLock.withLock { cachedOutset = outset }
        return outset
    }

    func runInk(_ attributes: NSDictionary) -> CGColor? {
        if let colors = inkColors, let i = attributes[LoomCoreTextBackend.inkKey.rawValue as NSString] as? Int, i < colors.count { return colors[i] }
        return LoomCoreTextBackend.foregroundColor(attributes)
    }

    func emojiRun() -> PickerEmojiRaster.Run? {
        if let cached = Self.inkLock.withLock({ pickerRun }) { return cached }
        guard let line = lines.first, let run = PickerEmojiRaster.Run(line) else { return nil }
        Self.inkLock.withLock { pickerRun = run }
        return run
    }

    func planInk() -> CGRect? { backgrounds.isEmpty ? ink() : nil }

    func ink() -> CGRect? {
        guard key.host != nil || (images.isEmpty && spoilers.isEmpty && quotes.isEmpty && backgrounds.allSatisfy { $0.shape == .plain }) else { return nil }
        if let cached = Self.inkLock.withLock({ cachedInk }) { return cached }
        guard let ink = measureInk() else { return nil }
        Self.inkLock.withLock { cachedInk = ink }
        return ink
    }

    private func measureInk() -> CGRect? {
        if let piece { return pieceInk(piece) }
        if key.host != nil {
            var out = hostGlyphInk ?? LoomEmbeddedText.inkBounds(lines: lines, origins: origins)
            for fill in backgroundFills where !fill.rect.isEmpty { out = out.union(fill.rect) }
            for fill in fills where !fill.rect.isEmpty { out = out.union(fill.rect) }
            for line in hostLineFills {
                for fill in line where !fill.rect.isEmpty { out = out.union(fill.rect) }
            }
            if let bounds = hostDecoration?.bounds, !bounds.isEmpty { out = out.union(bounds) }
            return out.isNull ? .zero : out
        }
        var out: CGRect
        if let glyph = Self.inkLock.withLock({ cachedGlyphInk }) {
            out = glyph == .zero ? .null : glyph
        } else {
            let decorated = key.underline || key.strike || !key.spans.isNull || key.markdown == LoomRichMarkdown.mode
            out = CGRect.null
            for (line, o) in zip(lines, origins) {
                var b = (minX: CGFloat.infinity, minY: CGFloat.infinity, maxX: -CGFloat.infinity, maxY: -CGFloat.infinity)
                guard LoomGlyphInk.shared.bounds(line, into: &b) else { return nil }
                if decorated {
                    let t = line.typographicBounds
                    b = (min(b.minX, t.minX), min(b.minY, t.minY), max(b.maxX, t.maxX), max(b.maxY, t.maxY))
                }
                guard b.maxX > b.minX, b.maxY > b.minY else { continue }
                out = out.union(CGRect(x: o.x + b.minX, y: o.y - b.maxY, width: b.maxX - b.minX, height: b.maxY - b.minY))
            }
            let glyph = out.isNull ? .zero : out
            Self.inkLock.withLock { cachedGlyphInk = glyph }
        }
        if !backgrounds.isEmpty {
            for (figure, _) in backgroundFigures() {
                if case let .rounded(rect, _) = figure, !rect.isEmpty {
                    out = out.union(rect)
                }
            }
        }
        return out.isNull ? .zero : out
    }

    var singleInk: CGColor?? {
        if inkResolved { return glyphInk }
        inkResolved = true
        glyphInk = singleInk(lines)
        return glyphInk
    }

    private func singleInk(_ lines: [LoomShapedLine]) -> CGColor?? {
        var first: CGColor?
        var seen = false
        for line in lines {
            for run in line.glyphRuns {
                let color = runInk(run.attributes)
                if let color, color.alpha == 0 { continue }
                if run.hasColorGlyphs { return .none }
                if !seen {
                    first = color
                    seen = true
                } else if first != color {
                    return .none
                }
            }
        }
        return .some(first)
    }

    func draw(in ctx: CGContext, color: CGColor, height: CGFloat, backingScale: CGFloat = 1, selection: (range: NSRange, color: CGColor)? = nil, spoiler: SpoilerMode = .hidden, isolated: Bool = false, onEmptyCanvas: Bool = false, within visible: ClosedRange<CGFloat>? = nil) {
        if key.host != nil {
            drawHost(in: ctx, color: color, backingScale: backingScale, selection: selection, spoiler: spoiler)
            return
        }
        drawSelection(selection, in: ctx)
        if !quotes.isEmpty || !backgrounds.isEmpty {
            let fills = LoomTextFills(onEmptyCanvas: onEmptyCanvas && selection == nil)
            drawQuotes(in: ctx, fills: fills)
            drawBackgrounds(in: ctx, fills: fills, within: visible)
        }
        let restore = !isolated || !images.isEmpty
        if restore { ctx.saveGState() }
        if !spoilers.isEmpty, spoiler != .shown {
            let rects = spoilerRects()
            if spoiler == .only {
                ctx.clip(to: rects)
            } else {
                ctx.addRects(rects)
                ctx.addRect(ctx.boundingBoxOfClipPath)
                ctx.clip(using: .evenOdd)
            }
        }
        Self.configureGlyphDrawing(in: ctx, smooth: smoothFonts(at: backingScale))
        ctx.setFillColor(color)
        ctx.setStrokeColor(color)
        let recolored = inkColors != nil
        if let piece {
            drawPiece(piece, recolored: recolored, color: color, in: ctx)
            if underlined { drawUnderlines(height: height, color: color, in: ctx) }
            if restore { ctx.restoreGState() }
            return
        }
        let spans = visible != nil ? inkSpans() : [], colors = colorRanges
        var fillMatchesDefault = true
        for (i, (line, o)) in zip(lines, origins).enumerated() {
            if let visible, i < spans.count, spans[i].bottom < visible.lowerBound || spans[i].top > visible.upperBound { continue }
            if !colors.isEmpty {
                let lineRange = line.characterRange
                let lineEnd = lineRange.location + lineRange.length
                var singleInk: CGColor?
                for (range, ink) in colors {
                    if range.location <= lineRange.location && range.location + range.length >= lineEnd {
                        singleInk = ink
                        break
                    }
                }
                let runs = line.glyphRuns
                let leavesColor = runs.contains { $0.isRightToLeft && $0.drifts }
                if let singleInk, !leavesColor, (!truncated || i < lines.count - 1) {
                    if !fillMatchesDefault {
                        ctx.saveGState()
                        ctx.setFillColor(singleInk)
                        line.draw(in: ctx, at: o)
                        ctx.restoreGState()
                    } else {
                        let sameAsDefault = singleInk === color || singleInk == color
                        if !sameAsDefault { ctx.setFillColor(singleInk) }
                        line.draw(in: ctx, at: o)
                        if !sameAsDefault { ctx.setFillColor(color) }
                    }
                } else {
                    if !leavesColor { ctx.saveGState() }
                    for run in runs {
                        if !run.isToken {
                            let units = run.characterRange
                            let unitsEnd = units.location + units.length
                            var runInk: CGColor?
                            for (range, ink) in colors {
                                if range.location <= units.location && range.location + range.length >= unitsEnd {
                                    runInk = ink
                                    break
                                }
                            }
                            if let runInk {
                                ctx.setFillColor(runInk)
                                run.draw(in: ctx, at: o)
                                continue
                            }
                        }
                        for part in run.parts(of: colors) {
                            if let ink = part.color { ctx.setFillColor(ink) }
                            part.run.draw(in: ctx, at: o, glyphs: part.glyphs)
                        }
                    }
                    if !leavesColor {
                        ctx.restoreGState()
                    } else {
                        fillMatchesDefault = false
                    }
                }
            } else if recolored {
                line.draw(in: ctx, at: o) { runInk($0) ?? color }
                ctx.setFillColor(color)
                fillMatchesDefault = true
            } else if usesNativeFont && !inks.isEmpty || TextBox.drifts(line) {
                for run in line.glyphRuns { run.draw(in: ctx, at: o) }
            } else {
                line.draw(in: ctx, at: o)
            }
        }
        if !fillMatchesDefault { ctx.setFillColor(color) }
        if !legacyStrikes.isEmpty { drawLegacyStrikes(color: color, in: ctx) }
        if underlined { drawUnderlines(height: height, color: color, in: ctx) }
        if restore { ctx.restoreGState() }
        if !images.isEmpty { drawImages(in: ctx, spoiler: spoiler) }
    }

    func inkSpan(_ line: LoomShapedLine, at origin: CGPoint) -> (top: CGFloat, bottom: CGFloat) {
        var ink = (minX: CGFloat.infinity, minY: CGFloat.infinity, maxX: -CGFloat.infinity, maxY: -CGFloat.infinity)
        guard LoomGlyphInk.shared.bounds(line, into: &ink) else {
            let bounds = LoomEmbeddedText.inkBounds(lines: [line], origins: [origin])
            return bounds.isNull ? (origin.y, origin.y) : (bounds.minY - CGFloat(TextBox.inkPad), bounds.maxY + CGFloat(TextBox.inkPad))
        }
        let typographic = line.typographicBounds
        return (origin.y - max(ink.maxY, typographic.maxY) - CGFloat(TextBox.inkPad), origin.y - min(ink.minY, typographic.minY) + CGFloat(TextBox.inkPad))
    }

    private func drawHost(in ctx: CGContext, color: CGColor, backingScale: CGFloat, selection: (range: NSRange, color: CGColor)?, spoiler: SpoilerMode) {
        ctx.saveGState()
        Self.configureGlyphDrawing(in: ctx, smooth: smoothFonts(at: backingScale))
        drawSelection(selection, in: ctx)
        if !quotes.isEmpty, spoiler != .only { drawQuotes(in: ctx) }
        if let decoration = hostDecoration {
            decoration.draw(ctx, spoiler == .only ? .glyphsOnly : .full) {
                if decoration.clipsGlyphsToSelection {
                    guard let selection else { return }
                    let clip = self.selectionRects(selection.range)
                    guard !clip.isEmpty else { return }
                    ctx.saveGState()
                    ctx.clip(to: clip)
                }
                self.drawHostGlyphs(in: ctx, color: color, spoiler: spoiler)
                if decoration.clipsGlyphsToSelection { ctx.restoreGState() }
            }
        } else {
            drawHostGlyphs(in: ctx, color: color, spoiler: spoiler)
        }
        ctx.restoreGState()
    }

    private func drawHostGlyphs(in ctx: CGContext, color: CGColor, spoiler: SpoilerMode) {
        ctx.saveGState()
        if !spoilers.isEmpty, spoiler != .shown {
            let rects = spoilerRects()
            if spoiler == .only {
                ctx.clip(to: rects)
            } else {
                ctx.addRects(rects)
                ctx.addRect(hostSpoilerMaskBounds ?? ctx.boundingBoxOfClipPath)
                ctx.clip(using: .evenOdd)
            }
        }
        drawFills(backgroundFills, in: ctx)
        ctx.setFillColor(color)
        ctx.setStrokeColor(color)
        for (index, (line, origin)) in zip(lines, origins).enumerated() {
            for run in line.glyphRuns { drawHostRun(run, at: origin, in: ctx) }
            if hostLineFills.indices.contains(index), !hostLineFills[index].isEmpty {
                drawFills(hostLineFills[index], in: ctx)
                ctx.setFillColor(color)
            }
        }
        drawFills(fills, in: ctx)
        ctx.restoreGState()
    }

    static func drifts(_ line: LoomShapedLine) -> Bool { line.glyphRuns.contains { $0.isRightToLeft && $0.drifts } }

    static func configureGlyphDrawing(in ctx: CGContext, smooth: Bool) {
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSmoothing(smooth)
        ctx.setShouldSmoothFonts(smooth)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    }

    private func drawSelection(_ selection: (range: NSRange, color: CGColor)?, in ctx: CGContext) {
        guard let selection else { return }
        let rects = selectionRects(selection.range)
        guard let height = rects.map(\.height).min() else { return }
        ctx.setFillColor(selection.color)
        if usesRectangularSelection {
            ctx.addRects(rects.map(\.standardized))
        } else {
            ctx.addPath(LoomSelectionShape.path(rects, radius: LoomSelectionShape.radius(lineHeight: height)))
        }
        ctx.fillPath()
    }

    private func drawFills(_ fills: [(rect: CGRect, color: CGColor)], in ctx: CGContext) {
        for fill in fills {
            ctx.setFillColor(fill.color)
            ctx.fill(fill.rect)
        }
    }

    func underlines(_ line: LoomShapedLine) -> [(minX: CGFloat, maxX: CGFloat, attributes: NSDictionary, slabs: [TextPieceSlab]?)] {
        zip(line.glyphRuns, line.directionRuns).compactMap { run, place in
            let attributes = run.attributes
            guard attributes[LoomCoreTextBackend.underlineKey.rawValue as NSString] != nil, let extent = place.extent else { return nil }
            let slabs = piece.map { piece -> [TextPieceSlab] in
                if attributes[LoomCoreTextBackend.truncationTokenKey.rawValue as NSString] != nil {
                    return piece.holdsToken ? [.whole] : []
                }
                return piece.slabs(of: run)
            }
            return (floor(extent.minX), ceil(extent.maxX), attributes, slabs)
        }
    }

    private func drawUnderlines(height: CGFloat, color: CGColor, in ctx: CGContext) {
        ctx.translateBy(x: 0, y: height)
        ctx.scaleBy(x: 1, y: -1)
        for (line, o) in zip(lines, origins) {
            for underline in underlines(line) {
                ctx.setFillColor(runInk(underline.attributes) ?? color)
                let rect = CGRect(x: o.x + underline.minX, y: height - o.y - 2, width: underline.maxX - underline.minX, height: 1)
                guard let slabs = underline.slabs else {
                    ctx.fill(rect)
                    continue
                }
                for slab in slabs {
                    let minX = pieceDevice(o.x + slab.minX, x: slab.minX, in: ctx), maxX = pieceDevice(o.x + slab.maxX, x: slab.maxX, in: ctx)
                    guard maxX > minX else { continue }
                    ctx.saveGState()
                    ctx.clip(to: CGRect(x: minX, y: rect.minY, width: maxX - minX, height: rect.height))
                    ctx.fill(rect)
                    ctx.restoreGState()
                }
            }
        }
        ctx.setFillColor(color)
    }

    private func drawImages(in ctx: CGContext, spoiler: SpoilerMode) {
        let scale = max(1, abs(ctx.ctm.a))
        let rects = embeddedRects(images.map { $0.range })
        for (item, rect) in zip(images, rects) {
            guard let rect = rect else { continue }
            if spoiler != .shown, isSpoiler(item.range) != (spoiler == .only) { continue }
            let image = item.image
            let w = CGFloat(image.width) / imageScale, h = CGFloat(image.height) / imageScale
            let x = floor((rect.midX - w / 2) * scale) / scale
            let y = floor((rect.midY - h / 2 + 1) * scale) / scale
            ctx.saveGState()
            ctx.translateBy(x: x, y: y + h)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.restoreGState()
        }
    }

    func drawBackgrounds(in ctx: CGContext, fills: LoomTextFills = LoomTextFills(), within visible: ClosedRange<CGFloat>? = nil) {
        for (figure, color) in backgroundFigures(within: visible) { figure.fill(color, fills: fills, in: ctx) }
    }

    static func fillBlock(_ rects: [CGRect], color: CGColor, in ctx: CGContext) {
        LoomSelectionShape.fillBlock(rects, color: color, outerRadius: LoomBackgroundFigure.blockOuterRadius(rects), innerRadius: LoomBackgroundFigure.blockInnerRadius, in: ctx)
    }
}

extension LoomBackgroundFigure {
    func fill(_ color: CGColor, fills: LoomTextFills, in ctx: CGContext) {
        switch self {
        case let .rounded(rect, radius):
            ctx.setFillColor(color)
            fills.roundedRect(rect, radius: radius, in: ctx)
        case let .pill(rect):
            fills.note(rect)
            TextBox.fillBlock([rect], color: color, in: ctx)
        case let .block(rects):
            TextBox.fillBlock(rects, color: color, in: ctx)
        }
    }
}

extension LoomEmbeddedText {
    static func inkBounds(lines: [LoomShapedLine], origins: [CGPoint]) -> CGRect {
        var out = CGRect.null
        for (line, origin) in zip(lines, origins) {
            for bounds in line.glyphRuns.map(\.imageBounds) {
                if !bounds.isEmpty {
                    out = out.union(CGRect(x: origin.x + bounds.minX, y: origin.y - bounds.maxY, width: bounds.width, height: bounds.height))
                }
            }
        }
        return out
    }
}
