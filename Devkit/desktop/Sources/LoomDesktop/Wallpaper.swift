import Foundation
import LoomCore

struct Wallpaper {
    let inks: [Ink]
    let phase: Int
    let duration: Double
    let rotation: CGFloat
    let canvas: Value?
    let pattern: WallpaperPattern?

    init?(_ value: Value, _ palette: Palette) {
        guard case let .record(g) = value, let plan = LoomWallpaperPlan(g, isDark: palette.isDark, theme: palette.wallpaper) else { return nil }
        inks = (plan.themeColors?.compactMap { Ink($0) } ?? plan.items.map { palette.ink(ColorRef($0), plan.fallback) }).map { $0.opaque(1) }
        pattern = WallpaperPattern(plan)
        phase = plan.phase
        duration = g["duration"]?.asDouble ?? 0.5
        rotation = plan.rotation
        canvas = g["canvas"]
    }

    var colors: [[Float]] { inks.map { [Float($0.r), Float($0.g), Float($0.b)] } }
}

struct WallpaperPattern {
    static let blend = Blend("softLightBlendMode")

    let name: String
    let picture: LoomPixelImage?
    let args: LoomWallpaperPatternArgs

    init?(_ plan: LoomWallpaperPlan) {
        guard plan.themePicture != nil || !plan.patternName.isEmpty else { return nil }
        (name, picture, args) = (plan.patternName, plan.themePicture, plan.pattern)
    }

    var blends: Bool { args.blend }

    func tiles(_ picture: CGSize, in frame: CGRect) -> [CGRect] {
        LoomWallpaperLayout.tileRects(bounds: frame.size, image: args.size ?? picture, tiled: args.tiled).map { tile in
            let y = args.fromBottom ? frame.height - tile.maxY : tile.minY
            return CGRect(x: frame.minX + tile.minX, y: frame.minY + y, width: tile.width, height: tile.height)
        }
    }
}

final class WallpaperMotion {
    struct PictureKey: Hashable {
        let width: Int
        let height: Int
        let colors: [[UInt32]]
        let positions: [UInt64]

        init(_ size: CGSize, _ colors: [[Float]], _ positions: [CGPoint]) {
            width = Int(size.width)
            height = Int(size.height)
            self.colors = colors.map { $0.map(\.bitPattern) }
            var coords: [UInt64] = []
            coords.reserveCapacity(positions.count * 2)
            for point in positions {
                coords.append(Double(point.x).bitPattern)
                coords.append(Double(point.y).bitPattern)
            }
            self.positions = coords
        }
    }

    struct Picture {
        let bgra: [UInt8]
        let width: Int
        let height: Int

        func frame(over area: CGRect) -> CGRect {
            area.insetBy(dx: -area.width / CGFloat(width - 2), dy: -area.height / CGFloat(height - 2))
        }
    }

    var turn = 0
    private var colors: [[Float]] = []
    private var size = CGSize.zero
    private var phase = 0
    private var from: [CGPoint] = []
    private var steps: [CGFloat] = []
    private var started = 0.0
    private var duration = 0.0
    private var shown: (step: CGFloat, picture: Picture)?

    func picture(_ wallpaper: Wallpaper, in frame: CGSize, at time: Double, reducesMotion: Bool = false) -> (picture: Picture, moving: Bool)? {
        var empty: [PictureKey: Picture] = [:]
        return picture(wallpaper, in: frame, at: time, reducesMotion: reducesMotion, cache: &empty, cachesStill: false)
    }

    func picture(_ wallpaper: Wallpaper, in frame: CGSize, at time: Double, reducesMotion: Bool = false, cache: inout [PictureKey: Picture], cachesStill: Bool = true) -> (picture: Picture, moving: Bool)? {
        let size = LoomWallpaperGradient.imageSize(frame), colors = wallpaper.colors
        guard size.width > 0, size.height > 0 else { return nil }
        if reducesMotion { steps = [] }
        var progress = step(at: time)
        if colors != self.colors || size != self.size && steps.isEmpty {
            (self.colors, phase, steps, shown) = (colors, wallpaper.phase, [], nil)
            progress = 1
        } else if wallpaper.phase != phase {
            from = positions(at: progress)
            duration = min(wallpaper.duration, 60)
            steps = !reducesMotion && wallpaper.duration > 0.001 && wallpaper.duration.isFinite ? LoomWallpaperGradient.morphSteps(duration: duration) : []
            (phase, started, shown) = (wallpaper.phase, time, nil)
            progress = steps.first ?? 1
        }
        if size != self.size {
            self.size = size
            shown = nil
        }
        if let shown, shown.step == progress { return (shown.picture, !steps.isEmpty) }
        let points = positions(at: progress)
        let picture: Picture
        if cachesStill, steps.isEmpty {
            let key = PictureKey(size, colors, points)
            if let cached = cache[key] {
                picture = cached
            } else {
                let made = Self.picture(size, colors, points)
                if cache.count >= 4 { cache.removeAll(keepingCapacity: true) }
                cache[key] = made
                picture = made
            }
        } else {
            picture = Self.picture(size, colors, points)
        }
        shown = (progress, picture)
        return (picture, !steps.isEmpty)
    }

    private func positions(at step: CGFloat) -> [CGPoint] {
        let end = LoomWallpaperGradient.positions(phase)
        return steps.isEmpty ? end : LoomWallpaperGradient.morphedPositions(from: from, to: end, step: step)
    }

    private func step(at time: Double) -> CGFloat {
        guard !steps.isEmpty else { return 1 }
        let place = max(0, time - started) / duration
        if place >= 1 {
            steps = []
            return 1
        }
        let index = place * Double(steps.count - 1), low = Int(index), part = CGFloat(index - Double(low))
        return steps[low] + (steps[min(low + 1, steps.count - 1)] - steps[low]) * part
    }

    static func picture(_ size: CGSize, _ colors: [[Float]], _ positions: [CGPoint]) -> Picture {
        let w = Int(size.width), h = Int(size.height)
        let inner = LoomWallpaperGradient.pixels(width: w, height: h, rowBytes: w * 4, colors: colors, positions: positions)
        var bgra: [UInt8] = []
        bgra.reserveCapacity((w + 2) * (h + 2) * 4)
        for y in -1...h {
            let row = min(h - 1, max(0, y)) * w * 4
            bgra += inner[row..<row + 4]
            bgra += inner[row..<row + w * 4]
            bgra += inner[row + (w - 1) * 4..<row + w * 4]
        }
        return Picture(bgra: bgra, width: w + 2, height: h + 2)
    }
}

extension Painter {
    func paint(_ wallpaper: Wallpaper, _ e: Element, _ c: Canvas, _ bounds: CGRect, _ radii: Radii) {
        spoil()
        let frame = CGRect(origin: bounds.origin, size: LoomWallpaperLayout.canvas(wallpaper.canvas, screen: screen) ?? bounds.size)
        let inks = wallpaper.inks
        let visible = bounds.intersection(frame)
        guard visible.width > 0, visible.height > 0 else { return }
        defer { if let pattern = wallpaper.pattern { paint(pattern, c, visible, frame, radii) } }
        switch inks.count {
        case 0: return
        case 1: c.fill(visible, radii, inks[0])
        case 2:
            let (from, to) = LoomWallpaperLayout.points(size: frame.size, rotation: wallpaper.rotation)
            func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * frame.width, y: p.y * frame.height) }
            let end = Self.stretched(point(from), point(to), frame.size)
            c.fill(visible, radii, nil, gradient: Self.linear(point(from), end, [(0, inks[1]), (1, inks[0])], visible.size))
        default:
            let motion = wallpapers[ObjectIdentifier(e)] ?? WallpaperMotion()
            wallpapers[ObjectIdentifier(e)] = motion
            motion.turn = turn
            guard let (picture, moving) = motion.picture(wallpaper, in: frame.size, at: time, reducesMotion: reducesMotion, cache: &wallpaperPictures) else { return }
            c.pixels(picture.bgra, width: picture.width, visible, picture: picture.frame(over: frame), radii)
            if moving { again(1.0 / 60) }
        }
    }

    private func paint(_ pattern: WallpaperPattern, _ c: Canvas, _ bounds: CGRect, _ frame: CGRect, _ radii: Radii) {
        guard let (id, size) = picture(of: pattern, in: frame.size) else { return }
        let tiles = pattern.tiles(size, in: frame)
        guard let first = tiles.first else { return }
        guard pattern.blends else {
            c.clipping(bounds, radii) { clipped in
                for tile in tiles {
                    if pattern.picture != nil || images.hostHandles(pattern.name), let id { _ = clipped.image(id, tile, picture: tile, Radii(), time: time, tint: nil) } else {
                        draw(pattern.name, clipped, tile, Radii(), mode: "stretch", current: Ink(0, 0, 0), tint: nil)
                    }
                }
            }
            return
        }
        guard let id, let blend = WallpaperPattern.blend else {
            Log.note("no blending for the vector pattern \(pattern.name)")
            return
        }
        c.pattern(id, blend, bounds, tile: first, columns: tiles.count, radii, opacity: min(1, Double(pattern.args.opacity)))
    }

    private func picture(of pattern: WallpaperPattern, in frame: CGSize) -> (id: UInt32?, size: CGSize)? {
        if let image = pattern.picture {
            if themePattern?.image !== image || themePattern?.picture.exists == false { themePattern = OwnedDerivedImage(image.packedPixels, width: UInt32(image.width)).map { (image, $0, turn) } }
            themePattern?.turn = turn
            return themePattern.map { ($0.picture.id, image.pixelSize) }
        }
        if images.hostHandles(pattern.name) {
            spoil()
            guard let shown = images.host?(pattern.name, pattern.args.size ?? frame) else { return nil }
            if let next = shown.next { expect(next) }
            return (shown.id, shown.size)
        }
        guard let art = images.art(pattern.name), !images.loading(pattern.name), let size = images.size(pattern.name) else { return nil }
        guard case let .bitmap(id, _) = art else { return (nil, size) }
        return (id, size)
    }
}
