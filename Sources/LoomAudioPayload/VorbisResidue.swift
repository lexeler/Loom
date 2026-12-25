struct VorbisResidue {
    private let kind: Int
    private let start: Int
    private let end: Int
    private let size: Int
    private let classes: Int
    private let chooser: Int
    private let choices: Int
    private let books: [[Int?]]
    private let passes: Int

    init(_ bits: inout VorbisBits, books all: [VorbisBook]) throws {
        kind = bits.read(16)
        (start, end, size, classes, chooser) = (bits.read(24), bits.read(24), bits.read(24) + 1, bits.read(6) + 1, bits.read(8))
        let flags = (0..<classes).map { _ -> Int in
            let low = bits.read(3)
            return bits.flag() ? low | bits.read(5) << 3 : low
        }
        let books = flags.map { flags in (0..<8).map { flags >> $0 & 1 == 1 ? bits.read(8) : nil } }
        passes = VorbisBits.width(flags.reduce(0, |))
        guard kind <= 2, start <= end, all.indices.contains(chooser), bits.left >= 0,
              books.joined().allSatisfy({ $0.map { all.indices.contains($0) && all[$0].hasValues } ?? true }) else { throw LoomAudioPayloadError.badFormat }
        let mostWidth = kind == 0 ? size : Int.max
        self.books = books.map { $0.map { $0.flatMap { all[$0].dimensions <= mostWidth ? $0 : nil } } }
        var choices = 1
        for _ in 0..<all[chooser].dimensions where classes > 1 {
            choices *= classes
            guard choices <= all[chooser].entries else { throw LoomAudioPayloadError.badFormat }
        }
        self.choices = choices
    }

    func decode(_ bits: inout VorbisBits, books all: [VorbisBook], into planes: inout [[Float]], channels: [Int], isHeard: [Bool], count: Int) {
        let heard = channels.filter { isHeard[$0] }
        guard !heard.isEmpty else { return }
        guard kind == 2 else {
            read(&bits, all, &planes, heard, count)
            return
        }
        var joined = [[Float](repeating: 0, count: count * channels.count)]
        read(&bits, all, &joined, [0], count * channels.count)
        for (offset, channel) in channels.enumerated() {
            for index in 0..<count { planes[channel][index] = joined[0][index * channels.count + offset] }
        }
    }

    private func read(_ bits: inout VorbisBits, _ all: [VorbisBook], _ planes: inout [[Float]], _ channels: [Int], _ count: Int) {
        let start = min(start, count), parts = (min(end, count) - start) / size, chooser = all[chooser], step = chooser.dimensions
        guard parts > 0 else { return }
        var kinds = [[Int]](repeating: [Int](repeating: 0, count: parts), count: channels.count)
        for pass in 0..<passes {
            for part in 0..<parts {
                if pass == 0, part % step == 0 {
                    for index in channels.indices {
                        guard var choice = chooser.decode(&bits), choice < choices else { return }
                        for place in (part..<(classes > 1 ? part + step : part)).reversed() {
                            if place < parts { kinds[index][place] = choice % classes }
                            choice /= classes
                        }
                    }
                }
                for (index, channel) in channels.enumerated() {
                    guard let book = books[kinds[index][part]][pass] else { continue }
                    guard add(&bits, all[book], to: &planes[channel], at: start + part * size) else { return }
                }
            }
        }
    }

    @inline(__always)
    private func add(_ bits: inout VorbisBits, _ book: VorbisBook, to plane: inout [Float], at start: Int) -> Bool {
        let width = book.dimensions, end = start + size
        if kind == 0 {
            let step = size / width
            var entries: [Int] = []
            for _ in 0..<step {
                guard let entry = book.decode(&bits) else { return false }
                entries.append(entry)
            }
            for (offset, entry) in entries.enumerated() {
                for index in 0..<width { plane[start + offset + index * step] += book.values[entry * width + index] }
            }
        } else {
            for offset in stride(from: start, to: end, by: width) {
                guard let entry = book.decode(&bits) else { return false }
                for index in 0..<min(width, end - offset) { plane[offset + index] += book.values[entry * width + index] }
            }
        }
        return true
    }
}
