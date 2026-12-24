import Foundation

struct SoundBuilder {
    private(set) var bytes: [UInt8] = []
    private(set) var count = 0

    mutating func write(_ value: Int, _ width: Int) {
        for shift in stride(from: width - 1, through: 0, by: -1) {
            if count.isMultiple(of: 8) { bytes.append(0) }
            bytes[count / 8] |= UInt8(value >> shift & 1) << UInt8(7 - count % 8)
            count += 1
        }
    }

    static func packet(_ body: (inout SoundBuilder) -> Void) -> [UInt8] {
        var bits = SoundBuilder()
        body(&bits)
        bits.write(7, 3)
        return bits.bytes
    }

    mutating func window(bands: Int = 10) {
        write(0, 4)
        write(bands, 6)
        write(0, 1)
    }

    mutating func channel(gain: Int = 200, lines: [Int: Int] = [:], pulses: [(offset: Int, amount: Int)] = [], isShared: Bool = false, sections: [(book: Int, bands: Int)] = [(1, 10)],
                          filters: [(value: Int, width: Int)] = [], codes: [(value: Int, width: Int)] = [], factors: (inout SoundBuilder) -> Void = { $0.write(0, 10) }) {
        write(gain, 8)
        if !isShared { window() }
        for section in sections {
            write(section.book, 4)
            write(section.bands, 5)
        }
        factors(&self)
        write(pulses.isEmpty ? 0 : 1, 1)
        if !pulses.isEmpty {
            write(pulses.count - 1, 2)
            write(2, 6)
            for pulse in pulses {
                write(pulse.offset, 5)
                write(pulse.amount, 4)
            }
        }
        write(filters.isEmpty ? 0 : 1, 1)
        for field in filters { write(field.value, field.width) }
        write(0, 1)
        for code in codes { write(code.value, code.width) }
        var band = 0
        for section in sections {
            for line in stride(from: band * 4, to: (band + section.bands) * 4, by: 4) where section.book == 1 && codes.isEmpty {
                switch lines[line] {
                case 1: write(16, 5)
                case -1: write(17, 5)
                default: write(0, 1)
                }
            }
            band += section.bands
        }
    }

    static func losslessPacket(_ residuals: [[Int]], width: Int, mix: (shift: Int, weight: Int) = (0, 0), mode: Int, shift: Int = 4, weights: [Int]) -> [UInt8] {
        packet { bits in
            let isPartial = residuals[0].count < 4
            for (value, size) in [(residuals.count - 1, 3), (0, 16), (isPartial ? 1 : 0, 1), (0, 3)] { bits.write(value, size) }
            if isPartial { bits.write(residuals[0].count, 32) }
            bits.write(mix.shift, 8)
            bits.write(mix.weight, 8)
            for _ in residuals {
                for (value, size) in [(mode, 4), (shift, 4), (4, 3), (weights.count, 5)] { bits.write(value, size) }
                for weight in weights { bits.write(weight, 16) }
            }
            for value in residuals.flatMap({ $0 }) {
                bits.write(511, 9)
                bits.write(value < 0 ? -2 * value - 1 : 2 * value, width)
            }
        }
    }

    static func lossless(_ depth: Int, _ packets: [[UInt8]], frames: Int, length: Int = 4, channels: Int = 1) -> Data {
        let settings = [depth, 40, 10, 14, channels].flatMap { number($0, 1) }
        let cookie = [number(length), [0], settings, number(255, 2), number(0, 8), number(44100)].flatMap { $0 }
        return coreAudio("alac", cookie: cookie, packets: packets, frames: frames, channels: channels)
    }

    static func setup(kind: Int = 2, rate: Int = 4, channels: Int, body: (inout SoundBuilder) -> Void = { $0.write(0, 3) }) -> [UInt8] {
        var bits = SoundBuilder()
        bits.write(kind, 5)
        bits.write(rate, 4)
        bits.write(channels, 4)
        body(&bits)
        return bits.bytes
    }

    static func descriptor(_ setup: [UInt8]) -> [UInt8] {
        let details: [UInt8] = [5, UInt8(setup.count)] + setup
        let decoder: [UInt8] = [4, UInt8(details.count + 13), 0x40, 0x15] + number(0, 11) + details
        let head: [UInt8] = [3, UInt8(decoder.count + 3), 0, 0, 0]
        return head + decoder
    }

    static func number(_ value: Int, _ width: Int = 4) -> [UInt8] { (0..<width).map { UInt8(truncatingIfNeeded: value >> ((width - 1 - $0) * 8)) } }

    static func coreAudio(_ format: String, cookie: [UInt8]? = nil, packets: [[UInt8]], skipped: Int = 0, frames: Int, rate: Double = 44100, channels: Int) -> Data {
        var table = [number(packets.count, 8), number(frames, 8), number(skipped), number(0)].flatMap { $0 }
        for packet in packets { table += packet.count > 127 ? [UInt8(packet.count >> 7 | 128), UInt8(packet.count & 127)] : [UInt8(packet.count)] }
        let description = [number(Int(rate.bitPattern), 8), Array(format.utf8), number(0, 8), number(1024), number(channels), number(0)].flatMap { $0 }
        var chunks: [(name: String, body: [UInt8])] = [("desc", description), ("free", [1, 2, 3]), ("pakt", table)]
        if let cookie { chunks.append(("kuki", cookie)) }
        chunks.append(("data", number(0) + packets.flatMap { $0 }))
        return coreAudio(chunks)
    }

    static func coreAudio(_ chunks: [(name: String, body: [UInt8])]) -> Data {
        chunks.reduce(into: Data("caff".utf8) + Data([0, 1, 0, 0])) { file, chunk in
            file += Data(chunk.name.utf8)
            file += Data(number(chunk.body.count, 8))
            file += Data(chunk.body)
        }
    }

    static func movie(_ setup: [UInt8], packets: [[UInt8]], copies: Int = 1, chunks: [Int]? = nil, edit: (start: Int, length: Int)? = nil, gaps: String? = nil) -> Data {
        func box(_ name: String, _ parts: [UInt8]...) -> [UInt8] {
            let body = parts.flatMap { $0 }
            return number(body.count + 8) + Array(name.utf8) + body
        }
        func words(_ values: Int...) -> [UInt8] { values.flatMap { number($0) } }
        let head = box("ftyp", Array("M4A ".utf8), words(0)), setup = box("esds", words(0), descriptor(setup))
        let sound = box("mp4a", number(0, 6), number(1, 2), number(0, 8), number(2, 2), number(16, 2), words(0, 44100 << 16), setup)
        let count = packets.count * copies, chunks = chunks ?? [packets.count]
        let runs = box("stsc", words(0, chunks.count), chunks.enumerated().flatMap { number($0.offset + 1) + number($0.element) + number(1) })
        let sizes = box("stsz", words(0, 0, count), (0..<count).flatMap { number(packets[$0 % packets.count].count) })
        let starts = chunks.indices.map { index in packets.prefix(chunks[..<index].reduce(0, +)).reduce(head.count + 8) { $0 + $1.count } }
        let places = box("stco", words(0, copies * chunks.count), (0..<copies).flatMap { _ in starts.flatMap { number($0) } })
        let table = box("stbl", box("stsd", words(0, 1), sound), box("stts", words(0, 1, count, 1024)), runs, sizes, places)
        let handler = box("hdlr", words(0, 0), Array("soun".utf8), number(0, 13))
        let media = box("mdia", box("mdhd", words(0, 0, 0, 44100, 0, 0)), handler, box("minf", table))
        let edits = edit.map { box("edts", box("elst", words(0, 1, $0.length, $0.start, 65536))) } ?? []
        var notes: [UInt8] = []
        if let gaps {
            let mean = box("mean", words(0), Array("com.apple.iTunes".utf8)), name = box("name", words(0), Array("iTunSMPB".utf8))
            notes = box("udta", box("meta", words(0), box("ilst", box("----", mean, name, box("data", words(1, 0), Array(gaps.utf8))))))
        }
        let movie = box("moov", box("mvhd", words(0, 0, 0, 1000), number(0, 84)), box("trak", edits, media), notes)
        return Data([head, box("mdat", packets.flatMap { $0 }), movie].flatMap { $0 })
    }

    static func stream(_ packets: [[UInt8]], rate: Int = 4, channels: Int) -> Data {
        Data(packets.flatMap { packet in
            var bits = SoundBuilder()
            bits.write(0xfff1, 16)
            bits.write(1, 2)
            bits.write(rate, 4)
            bits.write(0, 1)
            bits.write(channels, 3)
            bits.write(0, 4)
            bits.write(packet.count + 7, 13)
            bits.write(0x7ff, 11)
            bits.write(0, 2)
            return bits.bytes + packet
        })
    }
}
