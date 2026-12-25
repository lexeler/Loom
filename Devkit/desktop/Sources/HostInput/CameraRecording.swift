#if os(Linux) || os(Windows)
import Foundation
import PlatformServices

package final class HiddenPreview: PlatformVideoSurface {
    package init() {}
    package func show(_ frame: PlatformVideoFrame) {}
    package func clear() {}
}

package struct CameraRecording {
    package static var makeLayer: () -> PlatformVideoSurface = { HiddenPreview() }

    private let base: PlatformServicing
    private let devices: PlatformCaptureDevices
    private let permissions: PlatformCapturePermissions
    private let makeSession: (String) -> PlatformCameraSession?

    package init(base: PlatformServicing, devices: PlatformCaptureDevices, permissions: PlatformCapturePermissions, makeSession: @escaping (String) -> PlatformCameraSession?) {
        (self.base, self.devices, self.permissions, self.makeSession) = (base, devices, permissions, makeSession)
    }

    package func storyCamera() -> PlatformStoryCamera {
        let layer = Self.makeLayer()
        return PortableStoryCamera(previewLayer: layer, surface: layer, devices: devices, permissions: permissions, makeSession: makeSession,
                                   makePhoto: { [base] in CameraStill($0)?.jpeg(base) })
    }

    package func roundMessages(makeWriter: @escaping PlatformMovieOpener, join: @escaping PortableVideoMessageMovies.Join) -> PlatformVideoMessageMovies {
        PortableVideoMessageMovies(makeLayer: Self.makeLayer, devices: devices, permissions: permissions, makeSession: makeSession, makeWriter: makeWriter, join: join)
    }
}
#endif
