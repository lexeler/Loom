import Foundation
import LoomCore

public final class LoomSnapshotImages: LoomImageSource {
    private var images: [String: LoomPixelImage] = [:]
    public var fallback: LoomImageSource?

    public init(fallback: LoomImageSource? = nil) {
        self.fallback = fallback
    }

    public func set(_ image: LoomPixelImage?, for name: String) {
        images[name] = image
    }

    public func handles(_ name: String) -> Bool {
        images[name] != nil || fallback?.handles(name) == true
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let image = images[name] else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        update(image, false)
        return nil
    }

    public func hasReadyImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions) -> Bool {
        images[name] != nil || fallback?.hasReadyImage(name, size: size, scale: scale, options: options) == true
    }

    static func captureScale(of size: CGSize, maximumPointSize: CGFloat?, requested: CGFloat?, window: CGFloat?) -> CGFloat? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let fit = maximumPointSize.map { min(1, $0 / max(size.width, size.height)) } ?? 1
        return max(1, requested ?? window ?? 2) * fit
    }
}
