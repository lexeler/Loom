#if os(Linux) || os(Windows)
import CLoomHost
import LoomCore
import LoomUI

final class PicturePixels: LoomPictureBackend {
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
#endif
