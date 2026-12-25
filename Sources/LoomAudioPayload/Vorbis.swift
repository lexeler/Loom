import Foundation

struct VorbisHeader {
    static let magic = [1] + Array("vorbis".utf8)

    let channels: Int
    let rate: Int
    let sizes: [Int]

    init(_ bytes: [UInt8], _ packet: Range<Int>) throws {
        var bits = try Self.open(bytes, packet, kind: 1)
        guard bits.read(32) == 0 else { throw LoomAudioPayloadError.unsupportedVersion }
        (channels, rate) = (bits.read(8), bits.read(32))
        bits.skip(96)
        sizes = [1 << bits.read(4), 1 << bits.read(4)]
        guard channels > 0, rate > 0, sizes[0] >= 64, sizes[0] <= sizes[1], sizes[1] <= 8192, bits.flag() else { throw LoomAudioPayloadError.badFormat }
    }

    static func open(_ bytes: [UInt8], _ packet: Range<Int>, kind: UInt8) throws -> VorbisBits {
        guard packet.count >= magic.count, bytes[packet.lowerBound] == kind, bytes[packet].dropFirst().starts(with: magic.dropFirst()) else { throw LoomAudioPayloadError.badFormat }
        return VorbisBits(bytes, (packet.lowerBound + magic.count)..<packet.upperBound)
    }
}

struct VorbisMapping {
    private static let mostCouples = 8

    let couples: [(magnitude: Int, angle: Int)]
    let floors: [Int]
    let groups: [(channels: [Int], residue: Int)]

    init(_ bits: inout VorbisBits, channels: Int, floors floorCount: Int, residues residueCount: Int) throws {
        guard bits.read(16) == 0 else { throw LoomAudioPayloadError.badFormat }
        let groupCount = bits.flag() ? bits.read(4) + 1 : 1, width = VorbisBits.width(channels - 1)
        couples = (0..<(bits.flag() ? bits.read(8) + 1 : 0)).map { _ in (bits.read(width), bits.read(width)) }
        guard couples.count <= Self.mostCouples, couples.allSatisfy({ $0 != $1 && $0 < channels && $1 < channels }), bits.read(2) == 0 else { throw LoomAudioPayloadError.badFormat }
        let owners = (0..<channels).map { _ in groupCount > 1 ? bits.read(4) : 0 }
        let parts = (0..<groupCount).map { _ -> (floor: Int, residue: Int) in
            bits.skip(8)
            return (bits.read(8), bits.read(8))
        }
        guard owners.allSatisfy({ $0 < groupCount }), parts.allSatisfy({ $0.floor < floorCount && $0.residue < residueCount }), bits.left >= 0 else {
            throw LoomAudioPayloadError.badFormat
        }
        floors = owners.map { parts[$0].floor }
        groups = parts.enumerated().map { index, part in (owners.indices.filter { owners[$0] == index }, part.residue) }
    }
}

struct VorbisDecoder {
    let header: VorbisHeader
    private let books: [VorbisBook]
    private let floors: [VorbisFloor]
    private let residues: [VorbisResidue]
    private let mappings: [VorbisMapping]
    private let modes: [(isLong: Bool, mapping: Int)]
    private let windows: [[SIMD4<Float>]]
    private var transforms: [AACTransform]
    private var spectra: [[Float]]
    private var lanes: [SIMD4<Float>]
    private var wave: [SIMD4<Float>]
    private var tails: [[SIMD4<Float>]]

    init(_ header: VorbisHeader, _ bytes: [UInt8], setup: Range<Int>) throws {
        var bits = try VorbisHeader.open(bytes, setup, kind: 5), room = VorbisBook.room()
        var books: [VorbisBook] = []
        for _ in 0..<(bits.read(8) + 1) { books.append(try VorbisBook(&bits, room: &room)) }
        for _ in 0..<(bits.read(6) + 1) { guard bits.read(16) == 0 else { throw LoomAudioPayloadError.badFormat } }
        let floors = try (0..<(bits.read(6) + 1)).map { _ in try VorbisFloor(&bits, books: books, sizes: header.sizes) }
        let residues = try (0..<(bits.read(6) + 1)).map { _ in try VorbisResidue(&bits, books: books) }
        let mappings = try (0..<(bits.read(6) + 1)).map { _ in try VorbisMapping(&bits, channels: header.channels, floors: floors.count, residues: residues.count) }
        modes = try (0..<(bits.read(6) + 1)).map { _ in
            let isLong = bits.flag(), isPlain = bits.read(32) == 0, mapping = bits.read(8)
            guard isPlain, mapping < mappings.count else { throw LoomAudioPayloadError.badFormat }
            return (isLong, mapping)
        }
        guard bits.flag(), bits.left >= 0 else { throw LoomAudioPayloadError.badFormat }
        (self.header, self.books, self.floors, self.residues, self.mappings) = (header, books, floors, residues, mappings)
        windows = header.sizes.map { size in
            (0..<(size / 8)).map { place in
                SIMD4((0..<4).map { lane in
                    let turn = sin(Double.pi * (Double(place * 4 + lane) + 0.5) / Double(size))
                    return Float(sin(Double.pi / 2 * turn * turn))
                })
            }
        }
        transforms = header.sizes.map { AACTransform(size: $0 / 2, divisor: 1) }
        spectra = [[Float]](repeating: [Float](repeating: 0, count: header.sizes[1] / 2), count: header.channels)
        lanes = [SIMD4<Float>](repeating: .zero, count: header.sizes[1] / 8)
        wave = [SIMD4<Float>](repeating: .zero, count: header.sizes[1] / 4)
        tails = [[SIMD4<Float>]](repeating: [], count: header.channels)
    }

    func size(_ bytes: [UInt8], _ packet: Range<Int>) throws -> Int {
        var bits = VorbisBits(bytes, packet)
        return header.sizes[try mode(&bits).isLong ? 1 : 0]
    }

    private func mode(_ bits: inout VorbisBits) throws -> (isLong: Bool, mapping: Int) {
        let isSound = !bits.flag(), index = bits.read(VorbisBits.width(modes.count - 1))
        guard isSound, modes.indices.contains(index), bits.left >= 0 else { throw LoomAudioPayloadError.badFormat }
        return modes[index]
    }

    mutating func decode(_ bytes: [UInt8], _ packet: Range<Int>, into planes: inout [[Float]]) throws {
        var bits = VorbisBits(bytes, packet)
        let mode = try mode(&bits), mapping = mappings[mode.mapping], kind = mode.isLong ? 1 : 0, count = header.sizes[kind] / 2
        if mode.isLong { bits.skip(2) }
        let shapes = mapping.floors.map { floors[$0].decode(&bits, books: books) }
        var isHeard = shapes.map { $0 != nil }
        for (magnitude, angle) in mapping.couples where isHeard[magnitude] || isHeard[angle] { (isHeard[magnitude], isHeard[angle]) = (true, true) }
        for channel in spectra.indices { for index in 0..<count { spectra[channel][index] = 0 } }
        for (channels, residue) in mapping.groups {
            residues[residue].decode(&bits, books: books, into: &spectra, channels: channels, isHeard: isHeard, count: count)
        }
        for (magnitude, angle) in mapping.couples.reversed() { separate(magnitude, angle, count) }
        for (channel, shape) in shapes.enumerated() {
            if let shape {
                floors[mapping.floors[channel]].apply(shape, to: &spectra[channel], count: count)
                for index in 0..<(count / 4) {
                    lanes[index] = SIMD4(spectra[channel][index * 4], spectra[channel][index * 4 + 1], spectra[channel][index * 4 + 2], spectra[channel][index * 4 + 3])
                }
                transforms[kind].inverse(lanes, at: 0, into: &wave)
            } else {
                for index in 0..<(count / 2) { wave[index] = .zero }
            }
            join(channel, count / 4, into: &planes[channel])
        }
    }

    private mutating func separate(_ magnitude: Int, _ angle: Int, _ count: Int) {
        var left: [Float] = [], right: [Float] = []
        swap(&left, &spectra[magnitude])
        swap(&right, &spectra[angle])
        for index in 0..<count {
            let first = left[index], second = right[index], other = (first > 0) == (second > 0) ? first - second : first + second
            left[index] = second > 0 ? first : other
            right[index] = second > 0 ? other : first
        }
        swap(&left, &spectra[magnitude])
        swap(&right, &spectra[angle])
    }

    private mutating func join(_ channel: Int, _ half: Int, into plane: inout [Float]) {
        let last = tails[channel].count
        if last > 0 {
            let shared = min(last, half), before = (last - shared) / 2, skipped = (half - shared) / 2, window = windows[shared == header.sizes[0] / 8 ? 0 : 1]
            func append(_ values: SIMD4<Float>) { for lane in 0..<4 { plane.append(values[lane]) } }
            for index in 0..<before { append(tails[channel][index]) }
            for index in 0..<shared {
                let falling = window[shared - 1 - index]
                append(tails[channel][before + index] * SIMD4(falling[3], falling[2], falling[1], falling[0]) + wave[skipped + index] * window[index])
            }
            for index in (skipped + shared)..<half { append(wave[index]) }
        }
        tails[channel] = Array(wave[half..<(2 * half)])
    }
}

extension SoundTrack {
    init(vorbis file: OggFile, limits: LoomAudioLimits) throws {
        guard file.packets.count > 3 else { throw LoomAudioPayloadError.truncated }
        let header = try VorbisHeader(file.bytes, file.packets[0])
        _ = try VorbisHeader.open(file.bytes, file.packets[1], kind: 3)
        let decoder = try VorbisDecoder(header, file.bytes, setup: file.packets[2])
        let marks = file.marks.filter { $0.packets > 3 }, longest = limits.maxFrames(sampleRate: header.rate)
        var last = 0, count = 0, start = 0
        for index in 3..<file.packets.count {
            let size = try decoder.size(file.bytes, file.packets[index])
            count += last == 0 ? 0 : (last + size) / 4
            last = size
            guard count / 2 <= longest else { throw LoomAudioPayloadError.limitExceeded }
            if let first = marks.first, first.packets == index + 1, !first.isLast { start = first.granule - count }
        }
        self.init(codec: .vorbis(decoder), packets: Array(file.packets[3...]), end: count)
        guard let final = marks.last, final.granule < 1 << 48 else { return }
        skipped = max(0, -start)
        if final.isLast { end = min(count, skipped + final.granule - max(0, start)) }
    }
}
