#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry

public final class LoomMenuShadowLayer: SimpleLayer {
    public static let inset = LoomMenuPlacement.shadowInset

    private let radius: CGFloat
    private let strength: Float
    private let drop: CGFloat
    private static var last: (look: [CGFloat], picture: LoomPixelImage?)?
    private var drawn: [CGFloat]?

    public init(radius: CGFloat, opacity: Float, drop: CGFloat = 0) {
        (self.radius, strength, self.drop) = (radius, opacity, drop)
        super.init()
    }

    public func update(roundedRect shape: CGRect, cornerRadius: CGFloat) {
        frame = shape.insetBy(dx: -Self.inset, dy: -Self.inset)
        contentsScale = Self.screenScale
        let corner = LoomMenuPanelLayout.corner(cornerRadius, in: shape), look = [shape.width, shape.height, corner, contentsScale, radius, CGFloat(strength), drop]
        guard drawn != look else { return }
        drawn = look
        if Self.last?.look != look { Self.last = (look, picture(shape.size, cornerRadius: corner, scale: contentsScale)) }
        contents = Self.last?.picture
    }

    private func picture(_ size: CGSize, cornerRadius: CGFloat, scale: CGFloat) -> LoomPixelImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let width = LoomBitmapPlan.side(size.width + Self.inset * 2, scale: scale), height = LoomBitmapPlan.side(size.height + Self.inset * 2, scale: scale)
        let half = CGSize(width: size.width * scale / 2, height: size.height * scale / 2), corner = cornerRadius * scale
        let middle = CGPoint(x: Self.inset * scale + half.width, y: Self.inset * scale + half.height)
        func coverage(_ x: Int, _ y: CGFloat) -> CGFloat {
            let across = abs(CGFloat(x) + 0.5 - middle.x) - half.width + corner, down = abs(y + 0.5 - middle.y) - half.height + corner
            return min(1, max(0, 0.5 - (hypot(max(0, across), max(0, down)) + min(0, max(across, down)) - corner)))
        }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width { pixels[(y * width + x) * 4 + 3] = UInt8((coverage(x, CGFloat(y) - drop * scale) * 255).rounded()) }
        }
        if let kernel = LoomImageBlur.kernelSize(radius: Double(radius * scale)) {
            LoomImageBlur.boxBlurARGB8888(&pixels, width: width, height: height, bytesPerRow: width * 4, kernel: kernel)
        }
        for y in 0..<height {
            for x in 0..<width {
                let at = (y * width + x) * 4 + 3
                pixels[at] = UInt8((CGFloat(pixels[at]) * CGFloat(strength) * (1 - coverage(x, CGFloat(y)))).rounded())
            }
        }
        return LoomBitmap.image(pixels, width: width, height: height, bytesPerRow: width * 4, space: LoomRasterSpace.sRGB)
    }
}
#endif
