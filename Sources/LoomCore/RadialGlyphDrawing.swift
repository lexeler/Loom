import LoomGeometry

public enum RadialGlyphDrawing: Equatable {
    case none
    case strokes([[LoomPoint]], width: CGFloat)
    case play(origin: LoomPoint, scale: CGFloat)
    case icon(String)
    case cancelIcon

    public init(_ glyph: RadialGlyph, diameter: CGFloat, ringInnerRadius: CGFloat, hasCancelIcon: Bool) {
        switch glyph {
        case .none, .impossible:
            self = .none
        case .success:
            let check = RadialProgressCheckmark(diameter: diameter)
            self = .strokes([[check.tip, check.corner, check.start]], width: check.lineWidth)
        case .fetching where hasCancelIcon:
            self = .cancelIcon
        case .fetching:
            let cross = RadialProgressGlyphGeometry.cross(diameter: diameter, ringInnerRadius: ringInnerRadius)
            self = .strokes([[cross.first.from, cross.first.to], [cross.second.from, cross.second.to]], width: cross.lineWidth)
        case .remote:
            let arrow = RadialProgressGlyphGeometry.arrow(diameter: diameter)
            self = .strokes([[arrow.stem.from, arrow.stem.to], [arrow.first.from, arrow.first.to, arrow.second.from]], width: arrow.lineWidth)
        case .play:
            self = .play(origin: RadialProgressPlayShape.origin(diameter: diameter), scale: RadialProgressPlayShape.scale(diameter: diameter))
        case let .icon(name):
            self = .icon(name)
        }
    }
}

public struct RadialMark: Equatable {
    public let drawing: RadialGlyphDrawing
    public let alpha: CGFloat
    public let scale: CGFloat
}

extension RadialBodyKey {
    public func marks(diameter: CGFloat, lineWidth: CGFloat, twist: Bool, scale: CGFloat, hasCancelIcon: Bool, minStemLength: CGFloat) -> [RadialMark] {
        let inner = RadialProgressGlyphGeometry.ringInnerRadius(diameter: diameter, lineWidth: lineWidth, twist: twist)
        var marks: [RadialMark] = []
        func add(_ content: RadialFrame.Content, _ alpha: CGFloat, _ scale: CGFloat) {
            guard alpha > 0.001 else { return }
            func mark(_ drawing: RadialGlyphDrawing) { marks.append(RadialMark(drawing: drawing, alpha: alpha, scale: scale)) }
            switch content {
            case let .morph(value, stem):
                let g = RadialProgressGlyphGeometry.morph(diameter: diameter, ringInnerRadius: inner, value: value)
                if stem, g.stem.length > minStemLength { mark(.strokes([[g.stem.from, g.stem.to]], width: g.lineWidth)) }
                mark(.strokes([[g.first.from, g.first.to], [g.second.from, g.second.to]], width: g.lineWidth))
            case let .glyph(glyph):
                switch RadialGlyphDrawing(glyph, diameter: diameter, ringInnerRadius: inner, hasCancelIcon: hasCancelIcon) {
                case .none: break
                case let .strokes(lines, width): for line in lines { mark(.strokes([line], width: width)) }
                case let drawing: mark(drawing)
                }
            }
        }
        if let old { add(old, oldAlpha, oldScale) }
        add(content, old == nil ? 1 : alpha, old == nil ? 1 : self.scale)
        if let flow {
            let path = RadialProgressFlowCache.path(diameter: diameter, center: RadialProgressGlyphGeometry.ringCenter(diameter: diameter, scale: scale), radius: RadialProgressGlyphGeometry.ringPathDiameter(diameter: diameter, lineWidth: lineWidth, twist: twist) / 2)
            let back = path.travel(flow)
            marks.append(RadialMark(drawing: .strokes([path.segment(from: back, to: back + path.stemLength)], width: path.arrowLineWidth + (lineWidth - path.arrowLineWidth) * flow), alpha: 1, scale: 1))
        }
        return marks
    }
}
