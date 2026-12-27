import Foundation
import LoomCore

typealias WallpaperMotion = LoomWallpaperMotion

extension LoomWallpaperMotion {
    func picture(_ wallpaper: Wallpaper, in frame: CGSize, at time: Double, reducesMotion: Bool = false) -> (picture: Picture, moving: Bool)? {
        picture(colors: wallpaper.colors, phase: wallpaper.plan.phase, duration: wallpaper.plan.duration, in: frame, at: time, reducesMotion: reducesMotion)
    }

    func picture(_ wallpaper: Wallpaper, in frame: CGSize, at time: Double, reducesMotion: Bool = false, cache: inout [PictureKey: Picture], cachesStill: Bool = true) -> (picture: Picture, moving: Bool)? {
        picture(colors: wallpaper.colors, phase: wallpaper.plan.phase, duration: wallpaper.plan.duration, in: frame, at: time, reducesMotion: reducesMotion, cache: &cache, cachesStill: cachesStill)
    }
}

struct Wallpaper {
    let inks: [Ink]
    let plan: LoomWallpaperPlan

    init?(_ value: Value, _ palette: Palette, maxDuration: Double = LoomMotionLimits.trusted.duration) {
        guard case let .record(g) = value, let plan = LoomWallpaperPlan(g, isDark: palette.isDark, maxDuration: maxDuration, theme: palette.wallpaper) else { return nil }
        inks = (plan.themeColors?.compactMap { Ink($0) } ?? plan.items.map { palette.ink(ColorRef($0), plan.fallback) }).map { $0.opaque(1) }
        self.plan = plan
    }

    var colors: [[Float]] { inks.map { [Float($0.r), Float($0.g), Float($0.b)] } }
}

extension LoomWallpaperPatternArgs {
    func tiles(_ picture: CGSize, in frame: CGRect) -> [CGRect] {
        LoomWallpaperLayout.tileFrames(in: frame, image: size ?? picture, tiled: tiled, fromBottom: fromBottom)
    }
}

extension Painter {
    private static let wallpaperBlend = Blend("softLightBlendMode")

    func paint(_ wallpaper: Wallpaper, _ e: Element, _ c: Canvas, _ bounds: CGRect, _ radii: Radii) {
        spoil()
        let frame = CGRect(origin: bounds.origin, size: LoomWallpaperLayout.canvas(wallpaper.plan.canvas, screen: screen) ?? bounds.size)
        let inks = wallpaper.inks
        let visible = bounds.intersection(frame)
        guard visible.width > 0, visible.height > 0 else { return }
        defer { if wallpaper.plan.hasPattern { paint(wallpaper.plan, c, visible, frame, radii) } }
        switch inks.count {
        case 0: return
        case 1: c.fill(visible, radii, inks[0])
        case 2:
            let (from, to) = LoomWallpaperLayout.points(size: frame.size, rotation: wallpaper.plan.rotation)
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

    private func paint(_ plan: LoomWallpaperPlan, _ c: Canvas, _ bounds: CGRect, _ frame: CGRect, _ radii: Radii) {
        guard let (id, size) = picture(of: plan, in: frame.size) else { return }
        let tiles = plan.pattern.tiles(size, in: frame)
        guard let first = tiles.first else { return }
        func drawTiles(_ canvas: Canvas) {
            canvas.clipping(bounds, radii) { clipped in
                for tile in tiles {
                    if let id, plan.themePicture != nil || images.hostHandles(plan.patternName) {
                        _ = clipped.image(id, tile, picture: tile, Radii(), time: time, tint: nil)
                    } else {
                        draw(plan.patternName, clipped, tile, Radii(), mode: "stretch", current: Ink(0, 0, 0), tint: nil)
                    }
                }
            }
        }
        guard plan.pattern.blend else { return drawTiles(c) }
        guard let blend = Self.wallpaperBlend else { return }
        let opacity = min(1, Double(plan.pattern.opacity))
        if let id {
            c.pattern(id, blend, bounds, tile: first, columns: tiles.count, radii, opacity: opacity)
        } else if opacity > 0, c.t.isStraight, !c.isFlat {
            _ = c.opaque(c.alpha * opacity).mixed(nil, blend) { canvas in
                drawTiles(canvas)
                return true
            }
        }
    }

    private func picture(of plan: LoomWallpaperPlan, in frame: CGSize) -> (id: UInt32?, size: CGSize)? {
        if let image = plan.themePicture {
            return picture(of: image)
        }
        if images.hostHandles(plan.patternName) {
            spoil()
            guard let shown = images.host?(plan.patternName, plan.pattern.size ?? frame) else { return nil }
            if let next = shown.next { expect(next) }
            return (shown.id, shown.size)
        }
        guard let art = images.art(plan.patternName), !images.loading(plan.patternName), let size = images.size(plan.patternName) else { return nil }
        guard case let .bitmap(id, _) = art else { return (nil, size) }
        return (id, size)
    }

    private func picture(of image: LoomPixelImage) -> (id: UInt32?, size: CGSize)? {
        if themePattern?.image !== image || themePattern?.picture.exists == false { themePattern = OwnedDerivedImage(image.packedPixels, width: UInt32(image.width)).map { (image, $0, turn) } }
        themePattern?.turn = turn
        return themePattern.map { ($0.picture.id, image.pixelSize) }
    }

    func themeWallpaperPicture() -> UInt32? {
        guard case let .pattern(image, _, _, _, _)? = palette.wallpaper().mode else { return nil }
        return picture(of: image)?.id
    }
}
