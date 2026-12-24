#if LOOM_PORTABLE
import Foundation
import LoomCore

public typealias LoomSampleBuffer = AnyObject

final class LoomPurgeableImages {
    static let sharedRegionLimit = 0
    let isPurged = true

    init?(copying images: [(LoomPixelImage, Data)]) { return nil }

    static func canStore(_ image: LoomPixelImage) -> Bool { false }
    static func pixelData(_ image: LoomPixelImage) -> Data? { nil }
    func makeImage(slice: Int = 0) -> LoomPixelImage? { nil }
    func simulatePurge() {}
}

extension LoomScopedImageCache {
    private struct Anchored {
        weak var host: LoomHost?
        let scope: LoomImageDisplayScope
    }

    private static let anchorLock = NSLock()
    private static var anchored: [ObjectIdentifier: Anchored] = [:]

    static func displayScope(for host: LoomHost) -> LoomImageDisplayScope? {
        closeLostScopes()
        anchorLock.lock()
        defer { anchorLock.unlock() }
        if let known = anchored[ObjectIdentifier(host)] { return known.scope }
        let scope = makeScope()
        anchored[ObjectIdentifier(host)] = Anchored(host: host, scope: scope)
        return scope
    }

    static func closeLostScopes() {
        anchorLock.lock()
        let lost = anchored.filter { $0.value.host == nil }
        for key in lost.keys { anchored[key] = nil }
        anchorLock.unlock()
        withExtendedLifetime(lost) {}
    }
}
#endif
