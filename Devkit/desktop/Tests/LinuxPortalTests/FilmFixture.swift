import Foundation
import PlatformServices

final class FilmProgram: PlatformServicing, PlatformMediaDecoding {
    private final class Sample: PlatformVideoBuffer {
        let frame: PlatformVideoFrame
        let time: PlatformVideoTime
        var presentationTime: Double { time.seconds }

        init(frame: PlatformVideoFrame, time: PlatformVideoTime) { (self.frame, self.time) = (frame, time) }
    }

    private final class Pictures: PlatformH264Encoder {
        private static let configuration = Data([1, 66, 0, 0x1f, 0xff, 0xe1, 0, 4, 0x67, 66, 0, 1, 1, 0, 4, 0x68, 0xeb, 0xec, 0xb2])
        private let timescale: Int32
        private let queue = DispatchQueue(label: "film-program-pictures")

        private let onPicture: () -> Void

        init(_ configuration: PlatformH264EncoderConfiguration, _ onPicture: @escaping () -> Void) { (timescale, self.onPicture) = (configuration.timescale, onPicture) }

        func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformVideoBuffer? { sampleBuffer as? Sample }

        func encode(_ buffer: PlatformVideoBuffer, completion: @escaping (PlatformH264Output) -> Void) -> Bool {
            guard let sample = buffer as? Sample else { return false }
            onPicture()
            let time = Int64((sample.time.seconds * Double(timescale)).rounded())
            queue.async {
                completion(.frame(PlatformH264Frame(data: Data(sample.frame.planes), decoderConfiguration: Self.configuration, presentationTime: time, duration: nil, isKeyFrame: true)))
            }
            return true
        }

        func finish() { queue.sync {} }
        func invalidate() {}
    }

    private final class Sounds: PlatformAACEncoder {
        let primingFrames: Int64 = 0
        private var waiting: [Float] = []

        func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformAudioBuffer? { PlatformAudioSampleBuffer(sampleBuffer) }

        func encode(_ buffer: PlatformAudioBuffer) -> [Data]? {
            guard let buffer = buffer as? PlatformAudioSampleBuffer, buffer.rate == 48_000, buffer.channels == 1 else { return nil }
            waiting += buffer.samples
            var packets: [Data] = []
            while waiting.count >= 1024 {
                packets.append(Self.packet(waiting.prefix(1024)))
                waiting.removeFirst(1024)
            }
            return packets
        }

        func finish() -> [Data]? {
            defer { waiting = [] }
            return waiting.isEmpty ? [] : [Self.packet(waiting + [Float](repeating: 0, count: 1024 - waiting.count))]
        }

        private static func packet(_ samples: some Sequence<Float>) -> Data {
            Data(samples.flatMap { sample -> [UInt8] in
                let value = UInt16(bitPattern: Int16(max(-32_768, min(32_767, (sample * 32_768).rounded()))))
                return [UInt8(truncatingIfNeeded: value), UInt8(value >> 8)]
            })
        }
    }

    private final class PictureReader: PlatformMediaPictureReader {
        private let film: Film
        private var next = 0

        init(_ film: Film) { self.film = film }

        func seek(to time: PlatformVideoTime) -> Bool {
            next = max(0, (film.pictures.firstIndex { $0.time > time.seconds + 1e-6 } ?? film.pictures.count) - 1)
            return true
        }

        func read() -> PlatformMediaRead<PlatformMediaPicture> {
            guard next < film.pictures.count else { return .ended }
            defer { next += 1 }
            guard let frame = PlatformVideoFrame(width: film.width, height: film.height, planes: film.pictures[next].planes),
                  let time = PlatformVideoTime(ticks: film.pictures[next].ticks, timescale: film.timescale) else { return .failed }
            return .next(PlatformMediaPicture(frame: frame, time: time))
        }
    }

    private final class SoundReader: PlatformMediaSoundReader {
        private let film: Film
        private var next = 0

        init(_ film: Film) { self.film = film }

        func seek(to time: PlatformVideoTime) -> Bool {
            next = min(Int(time.seconds * 48_000), film.sound.count)
            return true
        }

        func read() -> PlatformMediaRead<PlatformMediaSound> {
            guard next < film.sound.count, let time = PlatformVideoTime(ticks: Int64(next), timescale: 48_000) else { return .ended }
            let samples = film.sound[next ..< min(next + 1024, film.sound.count)]
            next = samples.endIndex
            return .next(PlatformMediaSound(samples: samples.map { Float($0) / 32_768 }, time: time))
        }
    }

    let base = Platform.headless()
    var edits = true
    var onPicture: () -> Void = {}

    var encoders: PlatformMovieEncoders {
        PlatformMovieEncoders(picture: { [self] in Pictures($0, onPicture) }, sound: { _ in Sounds() }, sample: { Sample(frame: $0, time: $1) })
    }

    var mediaEditing: PlatformMediaEditing? {
        guard edits else { return nil }
        let samples = PlatformMediaSampleMaker(picture: { Sample(frame: $0, time: $1) }, sound: { PlatformAudioSample(samples: $0, channels: $1, sampleRate: $2, time: $3) })
        return PortableMediaEditing(decoder: self, pictures: pictures, samples: samples) { PortableMovieWriter($0, $1, self.encoders) }
    }

    func contents(of url: URL) -> PlatformMediaContents? {
        guard let film = Film(url), let zero = PlatformVideoTime(ticks: 0, timescale: 1), let length = PlatformVideoTime(ticks: film.length, timescale: film.timescale),
              let heard = PlatformVideoTime(ticks: Int64(film.sound.count), timescale: 48_000) else { return nil }
        let picture = PlatformMediaContents.Picture(start: zero, duration: length, size: CGSize(width: film.width, height: film.height),
                                                    frameRate: Double(film.pictures.count) / length.seconds)
        let sound = film.sound.isEmpty ? nil : PlatformMediaContents.Sound(start: zero, duration: heard, sampleRate: 48_000, channels: 1, isAAC: true)
        return PlatformMediaContents(duration: length, picture: picture, sounds: sound.map { [$0] } ?? [])
    }

    func openPictures(of url: URL) -> PlatformMediaPictureReader? { Film(url).map(PictureReader.init) }
    func openSound(of url: URL, index: Int) -> PlatformMediaSoundReader? { Film(url).map(SoundReader.init) }

    var workspace: PlatformWorkspace { base.workspace }
    var accessibility: PlatformAccessibility { base.accessibility }
    var pasteboard: PlatformPasteboard { base.pasteboard }
    var screens: PlatformScreens { base.screens }
    var cursor: PlatformCursor { base.cursor }
    var haptics: PlatformHaptics { base.haptics }
    var sounds: PlatformSounds { base.sounds }
    var notifications: PlatformNotifications { base.notifications }
    var filePanels: PlatformFilePanels { base.filePanels }
    var sharing: PlatformSharing { base.sharing }
    var mediaControls: PlatformMediaControls { base.mediaControls }
    var capturePermissions: PlatformCapturePermissions = HeadlessCapturePermissions(statuses: [.video: .granted, .audio: .granted])
    var location: PlatformLocation { base.location }
    var userVerification: PlatformUserVerification { base.userVerification }
    var application: PlatformApplication { base.application }
    var input: PlatformInput { base.input }
    var glass: PlatformGlassFactory { base.glass }
    var formulaFonts: PlatformFormulaFonts { base.formulaFonts }
    var compositor: PlatformCompositor { base.compositor }
    func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }
}

struct Film {
    private(set) var width = 0, height = 0, timescale: Int32 = 1, length: Int64 = 0
    private(set) var pictures: [(planes: [UInt8], ticks: Int64, time: Double)] = []
    private(set) var sound: [Int16] = []
    private(set) var trackCount = 0

    init?(_ url: URL) {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let bytes = [UInt8](data)
        guard let movie = Self.boxes(bytes, 0 ..< bytes.count).first(where: { $0.name == "moov" }) else { return nil }
        for track in Self.boxes(bytes, movie.range) where track.name == "trak" {
            trackCount += 1
            var found: [String: Range<Int>] = [:]
            Self.collect(bytes, track.range, into: &found)
            guard let header = found["mdhd"], let kind = found["hdlr"], let size = found["tkhd"], let samples = Self.samples(bytes, found) else { return nil }
            let scale = Self.number(bytes, header.lowerBound + 12)
            if bytes[kind.lowerBound + 8 ..< kind.lowerBound + 12].elementsEqual("vide".utf8) {
                (width, height) = (Self.number(bytes, size.upperBound - 8) >> 16, Self.number(bytes, size.upperBound - 4) >> 16)
                (timescale, length) = (Int32(scale), samples.reduce(0) { $0 + $1.duration })
                pictures = samples.map { (Array(bytes[$0.range]), $0.time, Double($0.time) / Double(scale)) }
            } else {
                for packet in samples {
                    let start = packet.range.lowerBound
                    sound += (0 ..< min(1024, Int(packet.duration))).map { Int16(bitPattern: UInt16(bytes[start + 2 * $0]) | UInt16(bytes[start + 2 * $0 + 1]) << 8) }
                }
            }
        }
        guard length > 0 else { return nil }
    }

    var seconds: Double { Double(length) / Double(timescale) }

    private static func number(_ bytes: [UInt8], _ start: Int) -> Int { bytes[start ..< start + 4].reduce(0) { $0 << 8 | Int($1) } }

    private static func boxes(_ bytes: [UInt8], _ range: Range<Int>) -> [(name: String, range: Range<Int>)] {
        var start = range.lowerBound, found: [(name: String, range: Range<Int>)] = []
        while start + 8 <= range.upperBound {
            let size = number(bytes, start)
            guard size >= 8, start + size <= range.upperBound else { break }
            found.append((String(decoding: bytes[start + 4 ..< start + 8], as: UTF8.self), start + 8 ..< start + size))
            start += size
        }
        return found
    }

    private static func collect(_ bytes: [UInt8], _ range: Range<Int>, into found: inout [String: Range<Int>]) {
        for box in boxes(bytes, range) {
            found[box.name] = box.range
            if ["mdia", "minf", "stbl"].contains(box.name) { collect(bytes, box.range, into: &found) }
        }
    }

    private static func samples(_ bytes: [UInt8], _ found: [String: Range<Int>]) -> [(range: Range<Int>, time: Int64, duration: Int64)]? {
        func table(_ name: String, width: Int, header: Int = 8) -> [[Int]] {
            guard let range = found[name] else { return [] }
            return stride(from: range.lowerBound + header, to: range.upperBound, by: width * 4).map { row in (0 ..< width).map { number(bytes, row + $0 * 4) } }
        }
        guard let packets = found["stsz"] else { return nil }
        let equal = number(bytes, packets.lowerBound + 4), groups = table("stsc", width: 3)
        let sizes = equal > 0 ? Array(repeating: equal, count: number(bytes, packets.lowerBound + 8)) : table("stsz", width: 1, header: 12).map { $0[0] }
        let durations = table("stts", width: 2).flatMap { Array(repeating: Int64($0[1]), count: $0[0]) }
        var samples: [(range: Range<Int>, time: Int64, duration: Int64)] = [], time: Int64 = 0
        for (chunk, offset) in table("stco", width: 1).enumerated() {
            guard let group = groups.last(where: { $0[0] <= chunk + 1 }) else { return nil }
            var start = offset[0]
            for _ in 0 ..< group[1] {
                guard samples.count < sizes.count, samples.count < durations.count, start + sizes[samples.count] <= bytes.count else { return nil }
                let duration = durations[samples.count]
                samples.append((start ..< start + sizes[samples.count], time, duration))
                start = samples[samples.count - 1].range.upperBound
                time += duration
            }
        }
        return samples
    }
}
