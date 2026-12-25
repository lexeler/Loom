import Foundation
import LoomCore

public final class LoomPickedImages: LoomImageSource {
    public static let prefix = "picked:"
    private static var serial = 0

    public let limit: Int
    private let fallback: LoomImageSource?
    private var images: [(name: String, image: LoomPixelImage)] = []

    public init(limit: Int = 2, fallback: LoomImageSource? = nil) {
        self.limit = max(1, limit)
        self.fallback = fallback
    }

    public var count: Int { images.count }

    public func add(_ image: LoomPixelImage) -> String {
        LoomPickedImages.serial += 1
        let name = LoomPickedImages.prefix + String(LoomPickedImages.serial)
        images.append((name, image))
        if images.count > limit { images.removeFirst(images.count - limit) }
        return name
    }

    public func image(_ name: String) -> LoomPixelImage? {
        images.first(where: { $0.name == name })?.image
    }

    public func remove(_ name: String) {
        images.removeAll(where: { $0.name == name })
    }

    public func removeAll() {
        images.removeAll()
    }

    private func owns(_ name: String) -> Bool {
        name.hasPrefix(LoomPickedImages.prefix)
    }

    public func handles(_ name: String) -> Bool {
        owns(name) || fallback?.handles(name) == true
    }

    public func appliesTransforms(_ name: String) -> Bool {
        !owns(name) && fallback?.appliesTransforms(name) == true
    }

    public func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        !owns(name) && fallback?.drawsRowThumbInWindowSpace(name) == true
    }

    public func contentIdentity(_ name: String) -> String {
        owns(name) ? name : fallback?.contentIdentity(name) ?? name
    }

    public func thumbnailImage(_ name: String, size: CGSize, scale: CGFloat) -> LoomPixelImage? {
        owns(name) ? nil : fallback?.thumbnailImage(name, size: size, scale: scale)
    }

    public func hasReadyImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions) -> Bool {
        owns(name) ? image(name) != nil : fallback?.hasReadyImage(name, size: size, scale: scale, options: options) == true
    }

    public func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    public func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        if owns(name) {
            return image(name)?.pointSize(scale: max(1, scale))
        }
        return fallback?.imageSize(name, scale: scale)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            update(image(name), false)
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            update(image(name), false)
            return nil
        }
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }
}
