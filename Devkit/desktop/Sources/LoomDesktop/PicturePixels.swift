#if os(Linux) || os(Windows)
import CLoomHost
import Foundation
import LoomCore
import LoomUI

final class PicturePixels: LoomPictureBackend {
    private lazy var palette = try? Palette(file: nil, name: "Day")

    static func show(_ image: LoomPixelImage, as id: UInt32) -> Bool {
        var pixels: [UInt8] = []
        pixels.reserveCapacity(image.width * image.height * 4)
        for row in 0..<image.height {
            for at in stride(from: row * image.bytesPerRow, to: row * image.bytesPerRow + image.width * 4, by: 4) {
                pixels.append(image.pixels[at + 2])
                pixels.append(image.pixels[at + 1])
                pixels.append(image.pixels[at])
                pixels.append(image.pixels[at + 3])
            }
        }
        return loom_image_show(id, UInt32(image.width), UInt32(image.height), pixels, pixels.count)
    }

    func image(of picture: LoomVectorPicture) -> LoomPixelImage? {
        let width = picture.size.width * picture.scale, height = picture.size.height * picture.scale
        guard width > 0, height > 0, width.isFinite, height.isFinite, max(width, height) <= 4096 else { return nil }
        let columns = max(1, Int(width.rounded())), rows = max(1, Int(height.rounded()))
        guard let pixels = picture.vector.pixels(width: columns, height: rows, current: Ink(0, 0, 0, 1)),
              let image = LoomPixelImage(width: columns, height: rows, bytesPerRow: columns * 4, pixels: pixels) else { return nil }
        return LoomImage(image).image(scale: 1, tint: picture.tint)
    }
}

extension PicturePixels: LoomTextPictureBackend {
    func image(of texts: [LoomPlacedText], width: Int, height: Int, scale: CGFloat) -> LoomPixelImage? {
        guard Thread.isMainThread, let palette, let type = try? Typesetter(palette: palette, images: Images(icons: nil, media: nil)) else { return nil }
        let image = PictureSheet.image(CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale), scale: scale) { canvas in
            for text in texts { HostedText(text.layout, generation: 0, palette: palette).draw(on: canvas, at: text.origin, type: type, current: Ink(0, 0, 0)) }
        }
        return image.flatMap { $0.width == width && $0.height == height ? $0 : nil }
    }
}

extension PictureSheet {
    static func image(_ size: CGSize, scale: CGFloat, with painter: Painter? = nil, _ paint: (Canvas) -> Void) -> LoomPixelImage? {
        guard case let .drawn(width, height, texels) = PictureSheet().draw(size, scale: Double(scale), with: painter, paint) else { return nil }
        return LoomBitmap.image(texels.flatMap { [$0.z, $0.y, $0.x, $0.w] }, width: width, height: height, bytesPerRow: width * 4, space: LoomRasterSpace.sRGB)
    }
}

extension PicturePixels: LoomInkBackend {
    func draw(_ scene: LoomInkScene, in context: LoomDrawingContext, dirtyRect: CGRect) -> Bool { false }

    func image(of scene: LoomInkScene, width: Int, height: Int, space: LoomColorSpace?, over previous: LoomPixelImage?) -> LoomPixelImage? {
        guard scene.frame.width > 0, scene.frame.height > 0, let palette = try? Palette(scene.theme), let images = try? Images(icons: nil, media: nil) else { return nil }
        images.wear(scene.theme)
        let borrowsFonts = loom_ink_begin()
        defer { if borrowsFonts { loom_ink_end() } }
        let scale = Double(width) / Double(scene.frame.width), stretch = Double(height) / Double(scene.frame.height) / scale
        let painter = Painter(type: Typesetter(palette: palette, images: images), images: images, document: scene.document)
        painter.isFixture = true
        painter.scale = CGFloat(scale)
        let sheet = CGSize(width: scene.frame.width, height: scene.frame.height * CGFloat(stretch))
        guard case let .drawn(columns, rows, texels) = PictureSheet().draw(sheet, scale: scale, with: painter, { canvas in
            var canvas = canvas
            canvas.t = Affine.scale(1, stretch).then(canvas.t)
            _ = painter.paint(scene.root, size: scene.frame.size, background: Ink(0, 0, 0, 0), on: canvas)
        }) else { return nil }
        let under = previous.map { image in (0 ..< height).flatMap { image.pixels[$0 * image.bytesPerRow ..< $0 * image.bytesPerRow + width * 4] } }
        return Self.picture(texels, columns: columns, rows: rows, width: width, height: height, over: under, space: space)
    }

    private static func picture(_ texels: [SIMD4<UInt8>], columns: Int, rows: Int, width: Int, height: Int, over previous: [UInt8]?, space: LoomColorSpace?) -> LoomPixelImage? {
        var pixels = previous ?? [UInt8](repeating: 0, count: width * height * 4)
        for y in 0 ..< min(rows, height) {
            for x in 0 ..< min(columns, width) {
                let texel = texels[y * columns + x], start = (y * width + x) * 4, under = 255 - Int(texel.w)
                for (offset, level) in [texel.z, texel.y, texel.x, texel.w].enumerated() {
                    pixels[start + offset] = under == 255 ? pixels[start + offset] : UInt8(min(255, Int(level) + (Int(pixels[start + offset]) * under + 127) / 255))
                }
            }
        }
        return LoomBitmap.image(pixels, width: width, height: height, bytesPerRow: width * 4, space: space ?? LoomRasterSpace.sRGB)
    }
}

extension PicturePixels: LoomContextPictureBackend {
    func image(of text: LoomHostTextLayout, in frame: CGRect, scale: CGFloat) -> LoomPixelImage? {
        let width = Int((frame.width * scale).rounded()), height = Int((frame.height * scale).rounded())
        guard width > 0, height > 0, let palette = try? Palette(.light), let images = try? Images(icons: nil, media: nil) else { return nil }
        let borrowsFonts = loom_ink_begin()
        defer { if borrowsFonts { loom_ink_end() } }
        let painter = Painter(type: Typesetter(palette: palette, images: images), images: images, document: Document(nodes: []))
        painter.isFixture = true
        painter.scale = scale
        let hosted = HostedText(text, generation: 0, palette: palette)
        let drawn = PictureSheet().draw(frame.size, scale: Double(scale), with: painter) { canvas in
            painter.draw(hosted, at: CGPoint(x: -frame.minX, y: -frame.minY), ink: Ink(0, 0, 0, 1), canvas)
        }
        guard case let .drawn(columns, rows, texels) = drawn else { return nil }
        return Self.picture(texels, columns: columns, rows: rows, width: width, height: height, over: nil, space: nil)
    }

    func image(of ink: LoomInkScene, region: CGRect, scale: CGFloat) -> LoomPixelImage? {
        let width = Int((region.width * scale).rounded()), height = Int((region.height * scale).rounded())
        guard width > 0, height > 0, let palette = try? Palette(ink.theme), let images = try? Images(icons: nil, media: nil) else { return nil }
        images.wear(ink.theme)
        let borrowsFonts = loom_ink_begin()
        defer { if borrowsFonts { loom_ink_end() } }
        let painter = Painter(type: Typesetter(palette: palette, images: images), images: images, document: ink.document)
        painter.isFixture = true
        painter.scale = scale
        let drawn = PictureSheet().draw(region.size, scale: Double(scale), with: painter) { canvas in
            var canvas = canvas
            canvas.t = Affine.translation(-Double(region.minX), -Double(region.minY)).then(canvas.t)
            _ = painter.paint(ink.root, size: ink.frame.size, background: Ink(0, 0, 0, 0), on: canvas)
        }
        guard case let .drawn(columns, rows, texels) = drawn else { return nil }
        return Self.picture(texels, columns: columns, rows: rows, width: width, height: height, over: nil, space: nil)
    }
}
#endif
