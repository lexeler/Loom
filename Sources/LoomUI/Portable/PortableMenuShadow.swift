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
        let kernel = LoomImageBlur.kernelSize(radius: Double(radius * scale)), corner = cornerRadius * scale
        let even = Int((Self.inset + abs(drop)) * scale + corner) + 3 * (kernel ?? 0) / 2 + 3, spare = (across: max(0, width - 2 * even - 1), down: max(0, height - 2 * even - 1))
        let tile = tile(CGSize(width: size.width * scale - CGFloat(spare.across), height: size.height * scale - CGFloat(spare.down)), width: width - spare.across, height: height - spare.down, corner: corner, scale: scale, kernel: kernel)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let row = min(y, max(even, y - spare.down)) * (width - spare.across)
            for x in 0..<width { pixels[(y * width + x) * 4 + 3] = tile[(row + min(x, max(even, x - spare.across))) * 4 + 3] }
        }
        return LoomBitmap.image(pixels, width: width, height: height, bytesPerRow: width * 4, space: LoomRasterSpace.sRGB)
    }

    private func tile(_ size: CGSize, width: Int, height: Int, corner: CGFloat, scale: CGFloat, kernel: Int?) -> [UInt8] {
        let half = CGSize(width: size.width / 2, height: size.height / 2)
        let middle = CGPoint(x: Self.inset * scale + half.width, y: Self.inset * scale + half.height)
        func coverage(_ x: Int, _ y: CGFloat) -> CGFloat {
            let across = abs(CGFloat(x) + 0.5 - middle.x) - half.width + corner, down = abs(y + 0.5 - middle.y) - half.height + corner
            return min(1, max(0, 0.5 - (hypot(max(0, across), max(0, down)) + min(0, max(across, down)) - corner)))
        }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width { pixels[(y * width + x) * 4 + 3] = UInt8((coverage(x, CGFloat(y) - drop * scale) * 255).rounded()) }
        }
        if let kernel {
            LoomImageBlur.boxBlurARGB8888(&pixels, width: width, height: height, bytesPerRow: width * 4, kernel: kernel)
        }
        for y in 0..<height {
            for x in 0..<width {
                let at = (y * width + x) * 4 + 3
                pixels[at] = UInt8((CGFloat(pixels[at]) * CGFloat(strength) * (1 - coverage(x, CGFloat(y)))).rounded())
            }
        }
        return pixels
    }
}
#endif
