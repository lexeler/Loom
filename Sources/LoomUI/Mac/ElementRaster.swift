import LoomCore
import LoomGeometry

private struct MacRasterBackend: LoomRasterBackend {
    let space: CGColorSpace

    func makeContext(width: Int, height: Int) -> CGContext? {
        guard space.model == .rgb else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: space, bitmapInfo: LoomBitmap.bgra)
    }

    func scale(_ context: CGContext, x: CGFloat, y: CGFloat) { context.scaleBy(x: x, y: y) }
    func translate(_ context: CGContext, x: CGFloat, y: CGFloat) { context.translateBy(x: x, y: y) }
    func finish(_ context: CGContext) -> CGImage? { context.makeImage() }
}

public enum LoomRaster {
    static func capture(size: CGSize, scale: CGFloat, flipped: Bool, pixelLimit: Int = LoomRuntimeLimits.bitmapPixels, render: (CGContext) -> Void) -> CGImage? {
        MacRasterBackend(space: LoomRasterSpace.sRGB).capture(size: size, scale: scale, flipped: flipped, pixelLimit: pixelLimit, render: render)
    }

    public static func image(in rect: CGRect, scale: CGFloat, flipped: Bool = true, space: CGColorSpace = CGColorSpaceCreateDeviceRGB(),
                             draw: (CGContext) -> Void) -> CGImage? {
        MacRasterBackend(space: space).image(in: rect, scale: scale, flipped: flipped, draw: draw)
    }
}

extension LoomView {
    public func renderedImage(of rect: CGRect, scale: CGFloat) -> CGImage? {
        guard let root = layer else { return nil }
        return LoomRaster.image(in: rect, scale: scale, flipped: isFlipped) { root.render(in: $0) }
    }

    public func renderedImage(ofElement id: String, scale: CGFloat) -> (image: CGImage, frame: CGRect)? {
        guard let element = element(id: id) else { return nil }
        let frame = rect(of: element)
        guard let image = renderedImage(of: frame, scale: scale) else { return nil }
        return (image, frame)
    }
}
