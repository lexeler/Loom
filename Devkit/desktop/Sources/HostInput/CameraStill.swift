#if os(Linux) || os(Windows)
import CLoomHost
import Foundation
import PlatformServices

package extension LoomMovieFormat {
    init?(width: Int, height: Int, look: PlatformVideoFrame.Look, soundRate: Int = 0, kilobits: Int = 0) {
        guard let width = UInt32(exactly: width), let height = UInt32(exactly: height), let soundRate = UInt32(exactly: soundRate),
              let bitRate = UInt32(exactly: kilobits * 1000) else { return nil }
        self.init(width: width, height: height, turn: look.turn.rawValue, sound_rate: soundRate, bit_rate: bitRate, bt601: look.matrix == .bt601, full_range: look.isFullRange)
    }
}

package struct CameraStill {
    package let width: Int
    package let height: Int
    package let rgba: [UInt8]

    package init?(_ frame: PlatformVideoFrame) {
        guard let format = LoomMovieFormat(width: frame.width, height: frame.height, look: frame.look) else { return nil }
        var pixels = [UInt8](repeating: 0, count: frame.width * frame.height * 4)
        guard loom_movie_still(frame.planes, frame.planes.count, format, &pixels, pixels.count) else { return nil }
        (width, height, rgba) = (Int(frame.displaySize.width), Int(frame.displaySize.height), pixels)
    }

    package func jpeg(_ platform: PlatformServicing) -> Data? {
        PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(rgba)))
            .flatMap { platform.jpegData($0.storage, quality: 0.9) }
    }
}
#endif
