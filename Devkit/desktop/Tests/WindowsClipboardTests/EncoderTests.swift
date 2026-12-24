#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows
import XCTest
@testable import WindowsClipboard

final class EncoderTests: XCTestCase {
    private let platform = WindowsPlatform(FakeOwner())

    private func video(width: Int = 320, height: Int = 240) -> PlatformH264EncoderConfiguration {
        PlatformH264EncoderConfiguration(width: width, height: height, frameRate: 29.97, keyFrameInterval: 30, bitRate: 500_000, timescale: 90_000)
    }

    private func sample(_ index: Int, look: PlatformVideoFrame.Look = .init()) throws -> WindowsVideoSample {
        let luma = (0 ..< 240).flatMap { y in (0 ..< 320).map { x in
            let shade = x + y / 2 + index * 4
            return UInt8(40 + shade % 160)
        } }
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 320, height: 240, look: look, planes: luma + [UInt8](repeating: 128, count: 320 * 120)))
        return WindowsVideoSample(frame: frame, time: try XCTUnwrap(PlatformVideoTime(ticks: Int64(index) * 1001, timescale: 30_000)))
    }

    func testPicturesBecomeLengthPrefixedHighProfile() throws {
        let look = PlatformVideoFrame.Look(matrix: .bt601, isFullRange: true)
        let encoder = try XCTUnwrap(platform.makeH264Encoder(video()))
        let lock = NSLock()
        var frames: [PlatformH264Frame] = []
        for index in 0 ..< 70 {
            let buffer = try XCTUnwrap(encoder.prepareBuffer(from: try sample(index, look: look)))
            XCTAssertTrue(encoder.encode(buffer) { output in
                guard case let .frame(frame) = output else { return XCTFail("\(index)") }
                lock.withLock { frames.append(frame) }
            })
        }
        encoder.finish()
        let encoded = lock.withLock { frames }
        XCTAssertEqual(encoded.map(\.presentationTime), (0 ..< 70).map { $0 * 3003 })
        XCTAssertEqual(encoded.indices.filter { encoded[$0].isKeyFrame }, [0, 30, 60])
        let header = [UInt8](try XCTUnwrap(encoded.first?.decoderConfiguration))
        XCTAssertEqual(header.prefix(2), [1, 100])
        XCTAssertTrue(encoded.allSatisfy { $0.decoderConfiguration == Data(header) })
        for frame in encoded {
            var units: [UInt8] = [], bytes = [UInt8](frame.data)[...]
            while bytes.count > 4 {
                let length = bytes.prefix(4).reduce(0) { $0 << 8 | Int($1) }
                units.append(bytes[bytes.startIndex + 4] & 0x1F)
                bytes = bytes.dropFirst(4 + length)
            }
            XCTAssertTrue(bytes.isEmpty)
            XCTAssertEqual(units.contains(5), frame.isKeyFrame)
            XCTAssertTrue(Set(units).isDisjoint(with: [7, 8, 9]))
        }
    }

    func testAnExportCanStopAtAnyTime() throws {
        for count in [0, 1, 20] {
            for finishes in [false, true] {
                var encoder = platform.makeH264Encoder(video())
                for index in 0 ..< count {
                    let buffer = try XCTUnwrap(encoder?.prepareBuffer(from: try sample(index)))
                    XCTAssertEqual(encoder?.encode(buffer) { _ in }, true)
                }
                encoder?.invalidate()
                if finishes { encoder?.finish() }
                encoder = nil
            }
        }
    }

    func testSoundCoversTheWholeRecording() throws {
        for (rate, channels) in [(44_100, 2), (48_000, 2), (16_000, 1)] {
            let encoder = try XCTUnwrap(platform.makeAACEncoder(PlatformAACEncoderConfiguration(outputSampleRate: 44_100, outputChannels: 2, bitRate: 64_000)))
            let tone = (0 ..< rate).flatMap { frame in [Float](repeating: Float(sin(Double(frame) / Double(rate) * 1000 * 2 * .pi)) / 2, count: channels) }
            var packets: [Data] = []
            for part in 0 ..< 10 {
                let samples = Array(tone[part * tone.count / 10 ..< (part + 1) * tone.count / 10])
                let time = try XCTUnwrap(PlatformVideoTime(ticks: Int64(part), timescale: 10))
                packets += try XCTUnwrap(encoder.encode(try XCTUnwrap(encoder.prepareBuffer(from: PlatformAudioSample(samples: samples, channels: channels, sampleRate: rate, time: time)))))
            }
            packets += try XCTUnwrap(encoder.finish())
            let frames = packets.count * 1024 - Int(encoder.primingFrames)
            XCTAssertTrue((44_100 ..< 44_100 + 3 * 1024).contains(frames), "\(frames)")
            XCTAssertTrue((4_000 ... 16_000).contains(packets.reduce(0) { $0 + $1.count }))
        }
    }

    func testUnsupportedFormatsGiveNoEncoder() {
        XCTAssertNil(platform.makeH264Encoder(video(width: 321)))
        XCTAssertNil(platform.makeH264Encoder(video(height: 16)))
        XCTAssertNil(platform.makeAACEncoder(PlatformAACEncoderConfiguration(outputSampleRate: 22_050, outputChannels: 2, bitRate: 64_000)))
    }
}
#endif
