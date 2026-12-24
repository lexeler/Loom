#if os(Linux) || os(Windows)
import LoomCore
import LoomUI

final class PicturePixels: LoomPictureBackend {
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
