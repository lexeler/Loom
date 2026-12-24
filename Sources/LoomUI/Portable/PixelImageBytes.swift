#if LOOM_PORTABLE
import LoomCore
import LoomGeometry

extension LoomPixelGrid {
    #if canImport(CoreGraphics)
    init?(_ image: LoomPixelImage) {
        guard let bytes = image.bgraPixels(space: LoomRasterSpace.sRGB) else { return nil }
        self.init(width: image.width, height: image.height, bytesPerRow: bytes.bytesPerRow, pixels: bytes.pixels)
    }

    var image: LoomPixelImage? { .bgra(width: width, height: height, bytesPerRow: bytesPerRow, pixels: pixels, space: LoomRasterSpace.sRGB) }
    #else
    init?(_ image: LoomPixelImage) {
        self.init(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, pixels: image.pixels)
    }

    var image: LoomPixelImage? { LoomPixelImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: pixels) }
    #endif
}
#endif
