#if LOOM_PORTABLE
import Foundation
import LoomCore

extension LoomHostTextLayout {
    var plan: LoomHostTextPlan {
        LoomHostTextPlan(lines: min(lines.count, origins.count), backgroundFills: backgroundFills, lineFills: lineFills, fills: fills,
                         spoilers: spoilers.isEmpty ? nil : spoilers.map(\.rect), spoilerMaskBounds: spoilerMaskBounds, decoration: decoration)
    }

    public var needsTiles: Bool {
        decoration != nil || !spoilers.isEmpty && !(backgroundFills.isEmpty && fills.isEmpty && lineFills.allSatisfy(\.isEmpty))
    }

    public var drawnBounds: CGRect {
        let marks = (backgroundFills + fills + lineFills.flatMap { $0 }).filter { LoomRuntimeLimits.isSane($0.rect) }
        return marks.reduce(CGRect(origin: .zero, size: size).union(decoration?.bounds ?? .null)) { $0.union($1.rect) }
    }

    func picture(columns: Range<Int>, rows: Range<Int>, scale: CGFloat, color: LoomColor, selection: [CGRect] = []) -> LoomPixelImage? {
        guard let context = LoomBitmapContext(width: columns.count, height: rows.count) else { return nil }
        context.translateBy(x: -CGFloat(columns.lowerBound), y: CGFloat(rows.upperBound))
        context.scaleBy(x: scale, y: -scale)
        plan.draw(in: context, spoiler: .hidden, selection: { selection }) { lines in
            guard let letters = letters(of: lines, in: context.boundingBoxOfClipPath) else { return }
            context.draw(letters.layout, at: .zero, color: color, in: letters.area)
        }
        return context.makeImage()
    }

    private func letters(of range: Range<Int>, in area: CGRect) -> (layout: LoomHostTextLayout, area: CGRect)? {
        var shown: [Int] = [], reach = CGRect.null
        for index in range {
            let metrics = lines[index].metrics, top = origins[index].y - metrics.ascent - lineHeight
            let band = CGRect(x: area.minX, y: top, width: area.width, height: metrics.ascent + metrics.descent + lineHeight * 2).intersection(area)
            guard !band.isEmpty else { continue }
            shown.append(index)
            reach = reach.union(band)
        }
        guard !shown.isEmpty else { return nil }
        return LoomHostTextLayout(lines: shown.map { lines[$0] }, origins: shown.map { origins[$0] }, size: size, lineHeight: lineHeight, string: string as String,
                                  paletteIdentity: paletteIdentity, supported: true, spoilers: spoilers, trusted: true).map { ($0, reach) }
    }
}

public final class LoomHostTextTiles<Picture> {
    private struct Look: Equatable {
        let scale: CGFloat
        let color: LoomColor
        let selection: [CGRect]
    }

    private struct Pixels {
        let columns: Range<Int>
        let rows: Range<Int>

        init?(_ rect: CGRect, scale: CGFloat) {
            guard !rect.isEmpty, LoomRuntimeLimits.isSane(rect), scale > 0, scale < 100 else { return nil }
            columns = Int((rect.minX * scale).rounded(.down)) ..< Int((rect.maxX * scale).rounded(.up))
            rows = Int((rect.minY * scale).rounded(.down)) ..< Int((rect.maxY * scale).rounded(.up))
            if columns.isEmpty || rows.isEmpty { return nil }
        }
    }

    private static var side: Int { 1024 }

    private let layout: LoomHostTextLayout
    private let bounds: CGRect
    private let show: (LoomPixelImage) -> Picture?
    private var look: Look?
    private var tiles: [SIMD2<Int>: Picture]? = [:]

    public init(_ layout: LoomHostTextLayout, show: @escaping (LoomPixelImage) -> Picture?) {
        let outset = LoomTextOutset.standard
        (self.layout, self.show) = (layout, show)
        bounds = layout.drawnBounds.union(CGRect(origin: .zero, size: layout.size).insetBy(dx: -outset.width, dy: -outset.height))
    }

    public func tiles(in visible: CGRect, scale: CGFloat, color: LoomColor, selection: () -> [CGRect]) -> [(picture: Picture, frame: CGRect)]? {
        let look = Look(scale: scale, color: color, selection: layout.decoration?.clipsGlyphsToSelection == true ? selection() : [])
        if look != self.look { (self.look, tiles) = (look, [:]) }
        guard let kept = tiles, let whole = Pixels(bounds, scale: scale) else { return nil }
        guard let near = Pixels(bounds.intersection(visible), scale: scale) else { return [] }
        let rows = Self.cut(whole.rows, near: near.rows), columns = Self.cut(whole.columns, near: near.columns)
        var shown: [(picture: Picture, frame: CGRect)] = []
        func isNear(_ index: Int, _ parts: [(index: Int, pixels: Range<Int>)]) -> Bool { (parts[0].index - 1 ... parts[parts.count - 1].index + 1).contains(index) }
        tiles = kept.filter { isNear($0.key.x, columns) && isNear($0.key.y, rows) }
        for (row, down) in rows {
            for (column, across) in columns {
                let place = SIMD2(column, row)
                guard let picture = kept[place] ?? layout.picture(columns: across, rows: down, scale: scale, color: color, selection: look.selection).flatMap(show) else {
                    tiles = nil
                    return nil
                }
                tiles?[place] = picture
                shown.append((picture, CGRect(x: CGFloat(across.lowerBound) / scale, y: CGFloat(down.lowerBound) / scale, width: CGFloat(across.count) / scale, height: CGFloat(down.count) / scale)))
            }
        }
        return shown
    }

    private static func cut(_ whole: Range<Int>, near: Range<Int>) -> [(index: Int, pixels: Range<Int>)] {
        ((near.lowerBound - whole.lowerBound) / side ... (near.upperBound - 1 - whole.lowerBound) / side).map { index in
            let start = whole.lowerBound + index * side
            return (index, start ..< min(start + side, whole.upperBound))
        }
    }
}
#endif
