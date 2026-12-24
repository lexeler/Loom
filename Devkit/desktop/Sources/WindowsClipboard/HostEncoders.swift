#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformWindows

private final class HostEncoder {
    let id: UInt32

    init?(_ id: UInt32) {
        guard id != 0 else { return nil }
        self.id = id
    }

    deinit { loom_encoder_close(id) }

    func packets(after succeeded: Bool = true) -> [WindowsH264Packet]? {
        guard succeeded else { return nil }
        var packets: [WindowsH264Packet] = []
        while true {
            let info = loom_encoder_next(id)
            guard info.length > 0 else { return packets }
            var bytes = [UInt8](repeating: 0, count: info.length)
            guard loom_encoder_copy(id, &bytes, info.length) else { return nil }
            packets.append(WindowsH264Packet(bytes: bytes, time: info.time, isKeyFrame: info.key))
        }
    }
}

final class HostH264Session: WindowsH264Session {
    let header: [UInt8]
    private let encoder: HostEncoder

    init?(_ format: WindowsH264Format) {
        guard let encoder = HostEncoder(loom_h264_open(LoomH264Format(
            width: format.width, height: format.height, rate: format.frameRate, rate_base: format.frameRateBase,
            key_interval: format.keyFrameInterval, bit_rate: format.bitRate
        ))), let header = encoder.packets()?.first else { return nil }
        self.encoder = encoder
        self.header = header.bytes
    }

    func write(_ planes: [UInt8], time: Int64) -> [WindowsH264Packet]? {
        encoder.packets(after: loom_h264_planes(encoder.id, planes, planes.count, time))
    }

    func finish() -> [WindowsH264Packet]? { encoder.packets(after: loom_encoder_finish(encoder.id)) }
}

final class HostAACSession: WindowsAACSession {
    private let encoder: HostEncoder

    init?(_ format: WindowsAACFormat) {
        guard let encoder = HostEncoder(loom_aac_open(LoomAacFormat(
            input_rate: format.inputSampleRate, input_channels: format.inputChannels, rate: format.sampleRate,
            channels: format.channels, bit_rate: format.bitRate, priming: format.primingFrames
        ))) else { return nil }
        self.encoder = encoder
    }

    func write(_ samples: [Float]) -> [Data]? { data(encoder.packets(after: loom_aac_samples(encoder.id, samples, samples.count))) }

    func finish() -> [Data]? { data(encoder.packets(after: loom_encoder_finish(encoder.id))) }

    private func data(_ packets: [WindowsH264Packet]?) -> [Data]? { packets?.map { Data($0.bytes) } }
}
#endif
