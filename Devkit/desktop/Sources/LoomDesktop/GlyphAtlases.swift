import Foundation
import LoomCore
@_spi(LoomDesktop) import LoomUI

final class GlyphAtlas: Equatable {
    let cells: LoomShaderAtlas
    let texture: InstanceTexture

    init(cells: LoomShaderAtlas, texture: InstanceTexture) {
        self.cells = cells
        self.texture = texture
    }

    static func == (a: GlyphAtlas, b: GlyphAtlas) -> Bool { a === b }
}

struct GlyphInk {
    let mask: LoomTextMask
    let bounds: CGRect

    init?(_ glyph: String, _ face: Face, scale: CGFloat, centered: Bool, shaper: HostTextShaper) {
        let clusters = shaper.clusters(of: glyph, style: shaper.style(face))
        guard !clusters.isEmpty, !clusters.contains(where: \.hasColor) else { return nil }
        let start = centered ? -clusters.reduce(0) { $0 + $1.advance } / 2 : 0, fine: CGFloat = 8
        guard let mask = shaper.mask(of: glyph, face, italic: false, scale: Float(scale), x: Float(start)),
              let edge = shaper.mask(of: glyph, face, italic: false, scale: Float(fine), x: Float(start)) else { return nil }
        self.mask = mask
        bounds = CGRect(x: CGFloat(edge.x) / fine, y: CGFloat(edge.y) / fine, width: CGFloat(edge.width) / fine, height: CGFloat(edge.height) / fine)
    }

    func draw(into bgra: inout [UInt8], width: Int, cell: (x: Int, y: Int, width: Int, height: Int), origin: CGPoint) {
        let x = mask.x + Int(origin.x.rounded()), y = mask.y + Int(origin.y.rounded())
        for row in 0 ..< mask.height where y + row >= 0 && y + row < cell.height {
            for column in 0 ..< mask.width where x + column >= 0 && x + column < cell.width {
                let alpha = mask.bytes[row * mask.width + column], pixel = ((cell.y + y + row) * width + cell.x + x + column) * 4
                for channel in pixel ..< pixel + 4 { bgra[channel] = alpha }
            }
        }
    }
}

final class GlyphAtlases {
    typealias Plan = LoomGlyphAtlasPlan<GlyphInk?, GlyphInk>

    private struct Key: Hashable {
        let glyphs: [String]
        let face: Face
        let outline: Bool
        let scale: CGFloat
    }

    private struct Held {
        var atlas: GlyphAtlas?
        let pixels: Int
        var turn: Int
    }

    static let mostPixels = 2 * 1_048_576
    static let mostHeld = 64
    private let mostPixels: Int
    private var held: [Key: Held] = [:]
    private(set) var made = 0
    var pixels: Int { held.values.reduce(0) { $0 + ($1.atlas == nil ? 0 : $1.pixels) } }

    init(mostPixels: Int = GlyphAtlases.mostPixels) { self.mostPixels = mostPixels }

    func atlas(_ spec: LoomGlyphAtlasSpec, scale: CGFloat, in painter: Painter) -> GlyphAtlas? {
        atlas(spec, face: painter.palette.face(spec.font), scale: scale, shaper: painter.type.shaper, turn: painter.turn)
    }

    func atlas(_ spec: LoomGlyphAtlasSpec, face: Face, scale: CGFloat, shaper: HostTextShaper, turn: Int) -> GlyphAtlas? {
        let key = Key(glyphs: spec.glyphs, face: face, outline: spec.outline, scale: scale)
        if let known = held[key] {
            held[key]?.turn = turn
            if known.atlas != nil || known.pixels == 0 || !makes(room: known.pixels, turn: turn) { return known.atlas }
        }
        if held[key] == nil, held.count >= Self.mostHeld, let oldest = held.min(by: { $0.value.turn < $1.value.turn }) {
            guard oldest.value.turn + 1 < turn else { return nil }
            held[oldest.key] = nil
        }
        let plan = Self.plan(spec, face: face, scale: scale, shaper: shaper)
        let size = plan.map { $0.pixelWidth * $0.pixelHeight } ?? 0
        held[key] = Held(pixels: size, turn: turn)
        guard let plan, makes(room: size, turn: turn) else { return nil }
        made += 1
        let atlas = Self.render(plan)
        held[key]?.atlas = atlas
        return atlas
    }

    private func makes(room wanted: Int, turn: Int) -> Bool {
        var used = pixels
        guard used + wanted > mostPixels else { return true }
        let resting = held.filter { $0.value.atlas != nil && $0.value.turn + 1 < turn }.sorted { $0.value.turn < $1.value.turn }
        guard used + wanted - resting.reduce(0, { $0 + $1.value.pixels }) <= mostPixels else { return false }
        for (key, old) in resting where used + wanted > mostPixels {
            held[key] = nil
            used -= old.pixels
        }
        return true
    }

    static func plan(_ spec: LoomGlyphAtlasSpec, face: Face, scale: CGFloat, shaper: HostTextShaper) -> Plan? {
        if spec.outline {
            return Plan(outlines: spec.glyphs, scale: scale) { glyph, scale in
                GlyphInk(glyph, face, scale: scale, centered: true, shaper: shaper).flatMap {
                    LoomGlyphOutline(glyph: glyph, path: $0, bounds: $0.bounds, scale: scale)
                }
            }
        }
        guard let scale = Plan.scale(scale) else { return nil }
        let metrics = shaper.metrics(face)
        return Plan(glyphs: spec.glyphs, scale: scale) { glyph in
            let ink = GlyphInk(glyph, face, scale: scale, centered: false, shaper: shaper), bounds = ink?.bounds
            return (ink, CGFloat(shaper.width(of: glyph, style: shaper.style(face))), CGFloat(metrics.ascent), CGFloat(metrics.descent),
                    bounds.map { CGRect(x: $0.minX, y: -$0.maxY, width: $0.width, height: $0.height) } ?? .null)
        }
    }

    static func render(_ plan: Plan) -> GlyphAtlas? {
        var bgra = [UInt8](repeating: 0, count: plan.pixelWidth * plan.pixelHeight * 4)
        let (width, height) = plan.cellPixels
        func draw(_ ink: GlyphInk, _ index: Int, _ origin: CGPoint) {
            ink.draw(into: &bgra, width: plan.pixelWidth, cell: (index % plan.columns * width, index / plan.columns * height, width, height), origin: origin)
        }
        let origin = CGPoint(x: plan.originPixels.x, y: plan.originPixels.y)
        for (i, outline) in plan.outlines.enumerated() {
            draw(outline.path, i, CGPoint(x: origin.x - outline.rect.minX * plan.scale, y: origin.y - outline.rect.minY * plan.scale))
        }
        for (i, ink) in plan.lines.enumerated() {
            if let ink { draw(ink, i, origin) }
        }
        guard let texture = InstanceTexture(width: plan.pixelWidth, height: plan.pixelHeight, bgra: bgra) else { return nil }
        let atlas = LoomShaderAtlas(), cells = plan.cells()
        atlas.glyphCells = cells.byGlyph
        atlas.orderedCells = cells.ordered
        return GlyphAtlas(cells: atlas, texture: texture)
    }
}
