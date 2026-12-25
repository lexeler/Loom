import Foundation
import PlatformLinux
import PlatformServices

struct HostFilms {
    private static let trial = PlatformH264EncoderConfiguration(width: 320, height: 240, frameRate: 30, keyFrameInterval: 60, bitRate: 500_000, timescale: 90_000)
    let base: PlatformServicing

    var canBeWritten: Bool {
        let encoder = base.makeH264Encoder(Self.trial)
        encoder?.invalidate()
        return encoder != nil
    }

    func open(_ url: URL, _ format: PlatformMovieFormat) -> PlatformMovieWriter? {
        PortableMovieWriter(url, format, PlatformMovieEncoders(picture: base.makeH264Encoder, sound: base.makeAACEncoder, sample: { LinuxVideoSample(frame: $0, time: $1) }))
    }
}
