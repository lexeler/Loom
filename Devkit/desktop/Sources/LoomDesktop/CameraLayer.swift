#if (os(Linux) || os(Windows)) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import LoomCore
import LoomUI
import PlatformServices

final class CameraLayer: SimpleLayer, PlatformVideoSurface {
    private let lock = NSLock()
    private var waiting: LoomPixelImage??

    override init() {
        super.init()
        contentsGravity = .resizeAspectFill
        masksToBounds = true
    }

    func show(_ frame: PlatformVideoFrame) {
        present(CameraStill(frame).flatMap { LoomPixelImage(width: $0.width, height: $0.height, bytesPerRow: $0.width * 4, pixels: $0.rgba) })
    }

    func clear() { present(nil) }
    func setAspectFill(_ fill: Bool) { contentsGravity = fill ? .resizeAspectFill : .resizeAspect }

    private func present(_ picture: LoomPixelImage?) {
        let isFirst: Bool = lock.withLock {
            defer { waiting = .some(picture) }
            return waiting == nil
        }
        guard isFirst else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let next = self.lock.withLock({ () -> LoomPixelImage?? in
                defer { self.waiting = nil }
                return self.waiting
            }) else { return }
            self.contents = next
        }
        loom_host_signal()
    }
}
#endif
