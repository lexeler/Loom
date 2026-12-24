import CoreGraphics
import Foundation
import LoomCore
import LoomCoreAnimationCA

final class LoomPurgeableImages {
    struct Slice {
        let offset: Int
        let length: Int
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let colorSpace: CGColorSpace
        let bitmapInfo: CGBitmapInfo
        let shouldInterpolate: Bool
        let intent: CGColorRenderingIntent
    }

    static let sharedRegionLimit = 256 * 1024
    private static let sliceAlignment = 64

    let slices: [Slice]
    let regionSize: Int
    private let storage: NSPurgeableData
    private let lock = NSLock()
    private var discarded = false

    static func canStore(_ image: CGImage) -> Bool {
        guard let colorSpace = image.colorSpace, colorSpace.model == .rgb, !CGColorSpaceUsesExtendedRange(colorSpace) else {
            return false
        }
        if #available(macOS 11.0, *), CGColorSpaceUsesITUR_2100TF(colorSpace) {
            return false
        }
        return image.bitsPerComponent == 8 && image.bitsPerPixel == 32 && image.decode == nil && !image.isMask && image.width > 0 && image.height > 0 && image.bytesPerRow >= image.width * 4
    }

    static func pixelData(_ image: CGImage) -> Data? {
        guard canStore(image), let data = image.dataProvider?.data as Data?, data.count >= image.bytesPerRow * image.height else {
            return nil
        }
        return data
    }

    convenience init?(copying image: CGImage) {
        guard let data = LoomPurgeableImages.pixelData(image) else {
            return nil
        }
        self.init(copying: [(image, data)])
    }

    init?(copying images: [(CGImage, Data)]) {
        guard !images.isEmpty else {
            return nil
        }
        let storage = NSPurgeableData()
        var slices: [Slice] = []
        for (image, data) in images {
            guard let colorSpace = image.colorSpace else {
                storage.endContentAccess()
                return nil
            }
            let length = image.bytesPerRow * image.height
            guard data.count >= length else {
                storage.endContentAccess()
                return nil
            }
            let offset = storage.length
            slices.append(Slice(offset: offset, length: length, width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, colorSpace: colorSpace, bitmapInfo: image.bitmapInfo, shouldInterpolate: image.shouldInterpolate, intent: image.renderingIntent))
            storage.append(data.prefix(length))
            let padding = (LoomPurgeableImages.sliceAlignment - length % LoomPurgeableImages.sliceAlignment) % LoomPurgeableImages.sliceAlignment
            if padding > 0 {
                storage.increaseLength(by: padding)
            }
        }
        self.slices = slices
        self.regionSize = storage.length
        self.storage = storage
        storage.endContentAccess()
    }

    func makeImage(slice index: Int = 0) -> CGImage? {
        guard index >= 0, index < slices.count else {
            return nil
        }
        let slice = slices[index]
        lock.lock()
        guard !discarded, storage.beginContentAccess() else {
            discarded = true
            lock.unlock()
            return nil
        }
        let data = storage.subdata(with: NSRange(location: slice.offset, length: slice.length))
        storage.endContentAccess()
        lock.unlock()
        guard let provider = CGDataProvider(data: data as CFData) else {
            return nil
        }
        return CGImage(width: slice.width, height: slice.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: slice.bytesPerRow, space: slice.colorSpace, bitmapInfo: slice.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: slice.shouldInterpolate, intent: slice.intent)
    }

    var isPurged: Bool {
        lock.lock()
        defer { lock.unlock() }
        if !discarded, storage.isContentDiscarded() {
            discarded = true
        }
        return discarded
    }

    func simulatePurge() {
        lock.lock()
        storage.discardContentIfPossible()
        lock.unlock()
    }
}

extension LoomScopedImageCache {
    private static var scopeKey: UInt8 = 0

    static func displayScope(for host: LoomHost) -> LoomImageDisplayScope? {
        guard let anchor = host.displayScopeAnchor else { return nil }
        if let scope = objc_getAssociatedObject(anchor, &scopeKey) as? LoomImageDisplayScope { return scope }
        let scope = makeScope()
        objc_setAssociatedObject(anchor, &scopeKey, scope, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return scope
    }
}
