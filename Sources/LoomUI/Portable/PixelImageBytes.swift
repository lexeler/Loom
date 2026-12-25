#if LOOM_PORTABLE
import LoomCore
import LoomGeometry

extension LoomPixelGrid {
    init?(_ image: LoomPixelImage) {
        guard let bytes = image.bgraPixels(space: LoomRasterSpace.sRGB) else { return nil }
        self.init(width: image.width, height: image.height, bytesPerRow: bytes.bytesPerRow, pixels: bytes.pixels)
    }

    var image: LoomPixelImage? {
        guard LoomBitmapPlan.holds(pixels.count, width: width, height: height, bytesPerRow: bytesPerRow) else { return nil }
        return .bgra(width: width, height: height, bytesPerRow: bytesPerRow, pixels: pixels, space: LoomRasterSpace.sRGB)
    }
}
#endif
