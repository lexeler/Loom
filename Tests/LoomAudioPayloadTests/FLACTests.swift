import Foundation
import LoomAudioPayload
import XCTest

final class FLACTests: XCTestCase {
    private var state: UInt32 = 1
    private let limits = LoomAudioLimits.plugin

    private func random(_ count: Int) -> Int {
        state = state &* 1_664_525 &+ 1_013_904_223
        return Int(state >> 8) % count
    }

    private func wave(_ count: Int, _ depth: Int, noise: Int = 8) -> [Int] {
        let top = 1 << (depth - 1), step = random(90) + 5, spread = min(noise, top / 4 + 1)
        return (0..<count).map { min(top - 1, max(-top, (abs(($0 * step) % 512 - 256) - 128) * (top / 2) / 128 + random(spread) - spread / 2)) }
    }

    private func check(_ file: FLACBuilder, _ planes: [[Int]], _ name: @autoclosure () -> String = "", line: UInt = #line) throws {
        let payload = try LoomAudioPayload.decodeFile(file.file, limits: limits)
        XCTAssertNoThrow(try payload.validate(limits: limits), name(), line: line)
        XCTAssertEqual([payload.sampleRate, payload.channels, payload.frames], [file.rate, planes.count, planes[0].count], name(), line: line)
        XCTAssertEqual(payload.samples, planes.joined().map { Float($0) / Float(1 << (file.depth - 1)) }, name(), line: line)
    }

    private func reject(_ data: Data, _ expected: LoomAudioPayloadError = .badFormat, limits: LoomAudioLimits = .plugin, line: UInt = #line) {
        XCTAssertThrowsError(try LoomAudioPayload.decodeFile(data, limits: limits), line: line) { XCTAssertEqual($0 as? LoomAudioPayloadError, expected, line: line) }
    }

    func testFilesOfTheReferenceEncoderReturnTheExactSource() throws {
        for (data, rate, frames, isDeep, seed) in [(Self.stereoFile, 44100, 600, false, 2), (Self.deepFile, 48000, 300, true, 3)] as [(Data, Int, Int, Bool, UInt32)] {
            let payload = try LoomAudioPayload.decodeFile(data, limits: limits)
            XCTAssertEqual([payload.sampleRate, payload.channels, payload.frames], [rate, 2, frames])
            state = seed
            for frame in 0..<frames {
                for channel in 0..<2 {
                    state = state &* 1_664_525 &+ 1_013_904_223
                    let value = (abs((frame * (37 + channel * 8)) % 2048 - 1024) - 512) * 24 + Int(state >> 28) - 8
                    XCTAssertEqual(payload.samples[channel * frames + frame], isDeep ? Float(value << 8 | Int(state >> 8 & 255)) / 8_388_608 : Float(value) / 32768)
                }
            }
        }
    }

    func testEveryPredictorReturnsTheSourceAtEveryDepth() throws {
        for depth in 4...24 {
            var kinds: [FLACBuilder.Kind] = [.verbatim] + (0...4).map { .fixed($0) }
            kinds += (1...32).map { order in
                let precision = 2 + random(14), top = 1 << (precision - 1)
                return .linear((0..<order).map { $0 == 0 ? top - 1 : random(top) / (order + 1) - top / (2 * order + 2) }, precision: precision, shift: min(precision - 1, 15))
            }
            for kind in kinds {
                var file = FLACBuilder(depth: depth)
                let samples = wave(64, depth)
                file.add([samples], [.init(kind: kind, method: depth > 15 ? 1 : 0, parts: 1)])
                try check(file, [samples], "\(kind) at \(depth) bits")
            }
            var file = FLACBuilder(depth: depth)
            file.add([[Int](repeating: -1 << (depth - 1), count: 40)], [.init(kind: .constant)])
            try check(file, [[Int](repeating: -1 << (depth - 1), count: 40)])
        }
    }

    func testFramesOfEveryLengthReturnTheSourceForEveryPredictorOrder() throws {
        for depth in [16, 24] {
            for order in 1...32 {
                var file = FLACBuilder(depth: depth), source: [Int] = []
                let precision = order % 2 == 0 ? 6 : 14, top = 1 << (precision - 1)
                let taps = (0..<order).map { $0 == 0 ? top - 1 : random(top) / (order + 1) - top / (2 * order + 2) }
                for count in 32...49 {
                    let samples = wave(count, depth, noise: 1 << (count % 12))
                    file.add([samples], [.init(kind: .linear(taps, precision: precision, shift: precision - 1), method: 1)])
                    file.add([samples], [.init(kind: .fixed(order % 5), method: 1)])
                    source += samples + samples
                }
                try check(file, [source], "order \(order) at \(depth) bits")
            }
        }
    }

    func testEveryWayToWriteResidualsIsRead() throws {
        for method in 0...1 {
            for parts in 0...6 {
                for raw in 0..<4 {
                    for noise in [1, 9, 3000] {
                        var file = FLACBuilder(depth: 16)
                        let samples = wave(256, 16, noise: noise)
                        file.add([samples], [.init(kind: .fixed(random(5) % (256 >> parts + 1)), method: method, parts: parts, raw: raw == 0 ? [] : Set((0..<(1 << parts)).filter { $0 % raw == 0 }))])
                        try check(file, [samples], "method \(method), \(1 << parts) parts, raw \(raw), noise \(noise)")
                    }
                }
            }
        }
        for (parameter, value) in [(0, 200), (0, -90), (1, 700), (14, -30000), (3, 32767)] {
            var file = FLACBuilder(depth: 16)
            let samples = (0..<50).map { $0 % 7 == 3 ? value : 0 }
            file.add([samples], [.init(kind: .fixed(0), parameter: parameter)])
            try check(file, [samples], "parameter \(parameter)")
        }
    }

    func testStereoAndWastedBitsAreUndone() throws {
        for depth in [8, 16, 24] {
            for stereo in [8, 9, 10] {
                for wasted in [0, 1, 3, depth - 1] {
                    var file = FLACBuilder(channels: 2, depth: depth)
                    let top = 1 << (depth - 1)
                    let ends = [[top - 1, -top, -top, top - 1], [-top, top - 1, -top, top - 1]]
                    let planes = ends.map { end in (wave(192, depth) + end).map { $0 & -1 << wasted } }
                    let layout = FLACBuilder.Channel(kind: .fixed(1), method: 1)
                    file.add(FLACBuilder.split(planes[0], planes[1], stereo), [layout, layout], stereo: stereo)
                    let plain = FLACBuilder.Channel(kind: random(2) == 0 ? .verbatim : .fixed(2), wasted: wasted, method: 1)
                    file.add(planes, [plain, .init(kind: .linear([3, -1], precision: 4, shift: 1), wasted: wasted, method: 1)])
                    try check(file, planes.map { $0 + $0 }, "\(depth) bits, stereo \(stereo), \(wasted) wasted")
                }
            }
        }
    }

    func testEveryFrameHeaderIsRead() throws {
        for (code, count) in [(1, 192), (2, 576), (3, 1152), (4, 2304), (5, 4608), (8, 256), (9, 512), (12, 4096), (15, 32768)] {
            var file = FLACBuilder(block: 32768)
            file.add([[Int](repeating: 5, count: count)], [.init(kind: .constant)]) { bits in
                for (value, size) in [(0x7ffc, 15), (1, 1), (code, 4), (0, 12), (0, 8)] { bits.write(value, size) }
            }
            try check(file, [[Int](repeating: 5, count: count)])
        }
        for (code, rate, detail) in [(4, 8000, 0), (5, 16000, 0), (6, 22050, 0), (7, 24000, 0), (8, 32000, 0), (9, 44100, 0), (10, 48000, 0), (12, 11000, 11), (13, 11025, 11025), (14, 44100, 4410)] {
            for (width, depth) in [(0, 13), (1, 8), (2, 12), (4, 16), (5, 20), (6, 24)] {
                var file = FLACBuilder(rate: rate, depth: depth)
                file.add([[3, 3, 3]], [.init(kind: .constant)]) { bits in
                    for (value, size) in [(0x7ffc, 15), (0, 1), (6, 4), (code, 4), (0, 4), (width, 3), (0, 1), (0, 8), (2, 8), (detail, code == 12 ? 8 : code > 12 ? 16 : 0)] { bits.write(value, size) }
                }
                try check(file, [[3, 3, 3]], "rate \(code), depth \(width)")
            }
        }
        for number in [0, 127, 128, 0x7ff, 0x800, 0xffff, 0x10000, 0x1fffff, 0x3ffffff, 0x4000000, 0x7fffffff, 0xfffffffff] {
            var file = FLACBuilder()
            file.add([[7, 7]], [.init(kind: .constant)]) { FLACBuilder.header(&$0, count: 2, layout: 0, number: number) }
            try check(file, [[7, 7]], "number \(number)")
        }
        let good: [(Int, Int)] = [(0x7ffc, 15), (0, 1), (6, 4), (9, 4), (0, 4), (4, 3), (0, 1), (0, 8), (2, 8)]
        for (index, value) in [(0, 0x7ffd), (2, 0), (3, 15), (3, 10), (4, 1), (4, 11), (4, 15), (5, 3), (5, 6), (6, 1), (7, 0x80), (7, 0xff)] {
            var file = FLACBuilder()
            file.add([[3, 3, 3]], [.init(kind: .constant)]) { bits in
                for (place, field) in good.enumerated() { bits.write(place == index ? value : field.0, field.1) }
            }
            reject(file.file)
        }
    }

    func testMetadataAndTagsAreSkipped() throws {
        let samples = wave(100, 16)
        var file = FLACBuilder(total: 100, extra: [(3, [UInt8](repeating: 9, count: 18 * 40)), (1, []), (6, [UInt8](repeating: 255, count: 70000)), (126, [1])])
        file.add([samples], [.init()])
        try check(file, [samples])
        let expected = try LoomAudioPayload.decodeFile(file.file, limits: limits)
        let tag = Data("ID3".utf8) + Data([4, 0, 0, 0, 0, 1, 5]) + Data(repeating: 0x66, count: 133)
        XCTAssertEqual(try LoomAudioPayload.decodeFile(tag + file.file, limits: limits), expected)
        XCTAssertEqual(try LoomAudioPayload.decodeFile(file.file + Data("anything".utf8), limits: limits), expected)
        file.total = nil
        for tail in [Data("TAG".utf8) + Data(repeating: 7, count: 125), Data("APETAGEX".utf8) + Data(repeating: 7, count: 99), Data([0]), Data(repeating: 0, count: 5000)] {
            XCTAssertEqual(try LoomAudioPayload.decodeFile(file.file + tail, limits: limits), expected)
        }
        for tail in [Data("anything".utf8), Data("TAG".utf8) + Data(repeating: 7, count: 124), Data(repeating: 0, count: 50) + Data([1])] { reject(file.file + tail) }
        file.total = 101
        reject(file.file, .truncated)
        file.total = 99
        reject(file.file)
        for extra in [[(0, [UInt8](repeating: 0, count: 34))], [(127, [])]] as [[(Int, [UInt8])]] {
            var file = FLACBuilder(extra: extra.map { (kind: $0.0, bytes: $0.1) })
            file.add([samples], [.init()])
            reject(file.file)
        }
        reject(Data("fLaC".utf8), .truncated)
        for size in [101, 0xffffff] { reject(file.file.prefix(42) + Data([3] + SoundBuilder.number(size, 3)) + Data(repeating: 1, count: 100), .truncated) }
        reject(Data("fLaC".utf8) + Data([0x84, 0, 0, 0]) + file.file.dropFirst(42))
        reject(FLACBuilder().file)
    }

    func testAMissingFrameIsNoticed() throws {
        for (isBySample, step) in [(false, 1), (true, 40), (false, 40)] {
            var file = FLACBuilder()
            for index in 0..<5 {
                file.add([[Int](repeating: index, count: 40)], [.init(kind: .constant)]) {
                    FLACBuilder.header(&$0, count: 40, layout: 0, number: 126 + index * step, isBySample: isBySample)
                }
            }
            try check(file, [(0..<5).flatMap { [Int](repeating: $0, count: 40) }])
            for index in 1...3 {
                var damaged = file
                damaged.frames.remove(at: index)
                reject(damaged.file)
                damaged = file
                damaged.frames.swapAt(index, index + 1)
                reject(damaged.file)
                damaged = file
                damaged.frames.insert(damaged.frames[index], at: index)
                reject(damaged.file)
            }
        }
    }

    func testDamagedAndShortFilesAreRefused() throws {
        var file = FLACBuilder(channels: 2, total: 200)
        for _ in 0..<2 {
            let planes = [wave(100, 16), wave(100, 16)]
            file.add(FLACBuilder.split(planes[0], planes[1], 10), [.init(kind: .fixed(3), parts: 1, raw: [1]), .init(kind: .linear([5, -2], precision: 5, shift: 2))], stereo: 10)
        }
        let bytes = file.file
        XCTAssertNoThrow(try LoomAudioPayload.decodeFile(bytes, limits: limits))
        for bit in (42 * 8)..<(bytes.count * 8) {
            var damaged = bytes
            damaged[bit / 8] ^= 128 >> UInt8(bit % 8)
            XCTAssertThrowsError(try LoomAudioPayload.decodeFile(damaged, limits: limits), "bit \(bit)")
        }
        for count in 0..<bytes.count { XCTAssertThrowsError(try LoomAudioPayload.decodeFile(bytes.prefix(count), limits: limits), "\(count) bytes") }
    }

    func testImpossibleSubframesAreRefused() {
        func refuse(count: Int = 64, _ fields: [(Int, Int)], line: UInt = #line) {
            var bits = SoundBuilder(), file = FLACBuilder()
            FLACBuilder.header(&bits, count: count, layout: 0)
            bits.write(FLACBuilder.checksum(bits.bytes, 0x107, 8), 8)
            for (value, width) in fields { bits.write(value, width) }
            for _ in 0..<40 { bits.write(0x5555_5555, 32) }
            while bits.count % 8 != 0 { bits.write(0, 1) }
            bits.write(FLACBuilder.checksum(bits.bytes, 0x18005, 16), 16)
            file.frames = [bits.bytes]
            XCTAssertThrowsError(try LoomAudioPayload.decodeFile(file.file, limits: limits), line: line)
        }
        refuse([(1, 1)])
        for kind in [2, 7, 13, 31] { refuse([(kind, 7), (0, 1)]) }
        refuse([(1, 7), (1, 1), (1, 16)])
        refuse([(1, 7), (1, 1), (0, 60), (1, 1)])
        refuse(count: 3, [(12, 7), (0, 1)])
        refuse(count: 8, [(40, 7), (0, 1)])
        for method in [2, 3] { refuse([(8, 7), (0, 1), (method, 2), (0, 4), (4, 4)]) }
        refuse(count: 63, [(8, 7), (0, 1), (0, 2), (1, 4), (4, 4)])
        refuse([(12, 7), (0, 1), (0, 64), (0, 2), (5, 4), (4, 4)])
        refuse([(32, 7), (0, 1), (0, 16), (15, 4), (3, 5), (0, 16), (0, 2), (0, 4), (4, 4)])
        refuse([(32, 7), (0, 1), (0, 16), (4, 4), (31, 5), (0, 5), (0, 2), (0, 4), (4, 4)])
        refuse([(8, 7), (0, 1), (1, 2), (0, 4), (30, 5), (0, 40), (1, 1), (0, 30)])
    }

    func testOverflowingPredictionsStayInsideTheScale() throws {
        for depth in [4, 16, 24] {
            for order in [0, 1, 4, 32] {
                var bits = SoundBuilder(), file = FLACBuilder(depth: depth)
                FLACBuilder.header(&bits, count: 200, layout: 0)
                bits.write(FLACBuilder.checksum(bits.bytes, 0x107, 8), 8)
                bits.write(order < 32 ? 8 + order : 63, 7)
                bits.write(0, 1)
                for index in 0..<order { bits.write(index % 2 == 0 ? 1 << (depth - 1) - 1 : 1 << (depth - 1), depth) }
                if order == 32 { for (value, width) in [(14, 4), (0, 5)] + [(Int, Int)](repeating: (0x3fff, 15), count: 32) { bits.write(value, width) } }
                for (value, width) in [(1, 2), (0, 4), (31, 5), (31, 5)] { bits.write(value, width) }
                for index in order..<200 { bits.write(index % 3 == 0 ? 0x4000_0000 : 0x3fff_ffff, 31) }
                while bits.count % 8 != 0 { bits.write(0, 1) }
                bits.write(FLACBuilder.checksum(bits.bytes, 0x18005, 16), 16)
                file.frames = [bits.bytes]
                let payload = try LoomAudioPayload.decodeFile(file.file, limits: limits)
                XCTAssertTrue(payload.samples.allSatisfy { (-1..<1).contains($0) })
            }
        }
    }

    func testEveryCombinationOfHeaderFieldsIsReadOrRefused() throws {
        let counts = [1: 192, 2: 576, 3: 1152, 4: 2304, 5: 4608, 6: 200, 7: 300, 8: 256, 9: 512, 10: 1024, 11: 2048, 12: 4096, 13: 8192, 14: 16384, 15: 32768]
        let rates = [0: 44100, 1: 88200, 2: 176_400, 3: 192_000, 4: 8000, 5: 16000, 6: 22050, 7: 24000, 8: 32000, 9: 44100, 10: 48000, 11: 96000, 12: 44000, 13: 44100, 14: 44100]
        let depths = [0: 16, 1: 8, 2: 12, 4: 16, 5: 20, 6: 24, 7: 32], limits = LoomAudioLimits(maxFileBytes: 1 << 20, maxSeconds: 10, maxPayloadBytes: 1 << 22, minSampleRate: 1, maxSampleRate: 1 << 20, maxChannels: 8)
        for size in 0..<16 {
            for rate in 0..<16 {
                for layout in 0..<16 {
                    for width in 0..<8 where size == 6 || rate == 9 && (layout == 0 || width == 4) && size < 14 {
                        let channels = layout < 8 ? layout + 1 : 2, count = counts[size] ?? 16
                        var file = FLACBuilder(rate: rates[rate] ?? 44100, channels: channels, depth: depths[width] ?? 16, block: 32768)
                        file.add([[Int]](repeating: [1], count: channels), [FLACBuilder.Channel](repeating: .init(kind: .constant), count: channels), stereo: layout > 7 ? layout : nil) { bits in
                            for (value, length) in [(0x7ffc, 15), (0, 1), (size, 4), (rate, 4), (layout, 4), (width, 3), (0, 1), (0, 8)] { bits.write(value, length) }
                            if size == 6 { bits.write(199, 8) }
                            if size == 7 { bits.write(299, 16) }
                            if rate == 12 { bits.write(44, 8) }
                            if rate > 12, rate < 15 { bits.write(rate == 13 ? 44100 : 4410, 16) }
                        }
                        let payload = try? LoomAudioPayload.decodeFile(file.file, limits: limits), isGood = size > 0 && rate < 15 && layout < 11 && width != 3 && width != 7
                        XCTAssertEqual(payload.map { [$0.sampleRate, $0.channels, $0.frames] }, isGood ? [rates[rate] ?? 0, channels, count] : nil, "size \(size), rate \(rate), layout \(layout), width \(width)")
                    }
                }
            }
        }
    }

    func testEveryPartitionOrderFollowsTheOrderOfThePredictor() throws {
        for count in [16, 32, 96, 192] {
            for order in 0...32 where order <= count {
                for parts in 0...8 {
                    for raw in [[], [0], [1]] as [Set<Int>] {
                        var file = FLACBuilder()
                        let samples = wave(count, 16)
                        let weights = (0..<order).map { $0 == 0 ? 7 : 0 }
                        file.add([samples], [.init(kind: order < 5 ? .fixed(order) : .linear(weights, precision: 4, shift: 3), parts: parts, raw: raw)])
                        let isGood = count % (1 << parts) == 0 && count >> parts >= order
                        if isGood { try check(file, [samples], "\(count) samples, order \(order), \(1 << parts) parts, raw \(raw)") } else { reject(file.file) }
                    }
                }
            }
        }
    }

    func testLimitsAreCheckedBeforeTheMemoryIsTaken() throws {
        var file = FLACBuilder(channels: 2, block: 65535, total: 1 << 36 - 1)
        reject(file.file, .limitExceeded)
        file.total = nil
        for index in 0..<60 {
            file.add([[1], [2]], [.init(kind: .constant), .init(kind: .constant)]) { FLACBuilder.header(&$0, count: 65535, layout: 1, number: index) }
        }
        XCTAssertLessThan(file.file.count, 1200)
        reject(file.file, .limitExceeded)
        XCTAssertEqual(try LoomAudioPayload.decodeFile(file.file, limits: .standard).frames, 60 * 65535)
        file.frames.removeLast(59)
        reject(file.file, .limitExceeded, limits: LoomAudioLimits(maxFileBytes: 2000, maxSeconds: 60, maxPayloadBytes: 65535 * 8 + 15))
        XCTAssertNoThrow(try LoomAudioPayload.decodeFile(file.file, limits: LoomAudioLimits(maxFileBytes: 2000, maxSeconds: 60, maxPayloadBytes: 65535 * 8 + 16)))
        reject(file.file, .limitExceeded, limits: LoomAudioLimits(maxFileBytes: 20, maxSeconds: 60, maxPayloadBytes: 1 << 20))
        file.block = 4096
        reject(file.file)
        for (rate, channels, depth) in [(7999, 1, 16), (48001, 1, 16), (0, 1, 16), (44100, 3, 16), (44100, 8, 16), (44100, 1, 3), (44100, 1, 25), (44100, 1, 32)] {
            var file = FLACBuilder(rate: rate, channels: channels, depth: depth)
            file.add([[Int]](repeating: [1, 1], count: channels), [FLACBuilder.Channel](repeating: .init(kind: .constant), count: channels))
            reject(file.file)
        }
    }

    private static func decode(_ text: String) -> Data { Data(base64Encoded: text, options: .ignoreUnknownCharacters) ?? Data() }

    private static let stereoFile = decode("""
        ZkxhQ4AAACIBAAEAAAAAAAAACsRC8AAAAAAAAAAAAAAAAAAAAAAAAAAA//iJGABEFC/7LIMQyB4q0wkGD7S6CHlZidnI+CjaKTi4OiAOYAADyj4M0HEmkBQ+niL32Qp4+LjoiBgYWJAABvgD
        3ipOgh4uBRDdaoQpKGUzyrpxt4iKkJ0AAAAQnRBR8LUSMfDQElPtgu4MNqNVmT6UuRJrUwAAnuAAA0ZaZlpeYl56dopWXqo+HhHjIGDlbCbiYmWho0AAFIAGhN0VKnnjbyaV8qKzMGdMfeds
        pGLko+IAAAALVOwcjEQ0PIzSUvBc0ZPN19oiaZ+w8FHgOAAAAgoqJhIKMk4KQjYiSnXkIWEl66xrKOShIeFipIAANsAEiiqGt/PC4gZMdRYbPOvCyUzISFXaVs5AgAAAMIlJKTipMUL/8ryx
        DFhFiwUP7ufCO2IRC4hC4BAoyFQAAyUsmMogsAgELiAQOIQiKwuKRKHwGBwmVRsAq4Bb0NsW/rfvsFRBm7CcohkLhUXigAFuCvSiLw+PReNSGSSGJZIYhBYnFoVH4ZCIZHQAAsttgEARwyQ3
        9bsKIM4Qrf8SqKjXAAJ5HYZFInCIBAYFAYbHojEJkUpl0ngEaicEAcEASuQRuRR+HJZNJkk6YfmtP7zOSkAA9AeqQyKHReAxCOySQyKKwSFyCI/KJLAYVIpCAAEb6smi8aiMFhEAiFxKCwWB
        QaJxyGwuPROECkAANVK0OfJiCNUHzzuy3+8zEOg0fjwDDgCzwiFxaIxCGwyDwKFxBIRCYNDojGI/IJfHgAaIFWkMBkwPPf/4iRgBQxTn/et4ES+zguKMsvWVeJ8w8JHSMnOAdoAAB7xMDGR1
        HETEXDpK2Nw2kg/F6L+CR96oAAZAAEtW2VLWUMlMzU7JRkLIvKREPKxURAw0DDRcLDAAAAdJzzaJIPsI0gsykjMwRtt5qNk6aPjZypArAAABdWVbHRMlCnJSyzrQtbEJEBpDHjZCVhwADrAA
        2ZGUhIuFi5qDi4FEmxB1dyWHyitp5ow4AAAOQfEbFyUHIRcnCVFPHQsPGPEQcTER0nEw0VFQ4KMAAAMWEhZhFZ251pFchB00rZ0QeZk6SHnaSCAAfwADYj5KOkYeDkE/6n2C5iqaSNUvXq8T
        BwgAAAIcM+LiIKIjKOonYOKgBTn/+w5ESj5D5ITISTc3LsohUHAAG5RuOyyHw+LQGPxKSR+DwGINHojI51J4HIj4AAO1CobAIJGpa9ZFw8FAwMbNSMhFw0rWV4ADzcAABmxcZL0EXI01DAxU
        1NxNZaxLpPGIPCoQACdAwkeg8JgUIg0Cg8QmAQOFQqGxCCR+OQGKxgAAWNm4kmsqE1HCM6OF2u1NC8TCKwk1wABMo5H49J4xCIBA4DHZpEtjkIhMJgkFhEDggHDACJwqWyCEJetWjryDMXiP
        JevGI2ACIA5kwhchlUHgsDgsIhENgEIiBQCBwWCQGCQQAA/LzwGGxCEReNRB4LAIbHIzIpbGodE41H4YUQAAxCCDt7lmfOnjbVLwXNRD47HIRDwKSAGZgMWg0Tg0NhUAjAD00//4aRgCVzcU
        ///8iwzSkcffKeqIBCIETwAGeicMiUXhUNQ0y+azL/KIKxAIPCofGojGI7DANaAlZnnOf8nF0xSE3oNmHVFalmYhUZlEbABQDRRKDwuLR9Hk5Ib0+KHdMCgAA/eMGarYJZzRDYhAAXICxQ6P
        yCDweMReBJhc4r+K3i5KsR+UAAGtKTAIxH5RMY5DkKiRe0Kc3H1Ik8WeYAARaMwaKx6Jw6Im5CcNEKFnLJiPQCOg6YAIfGIDCIZDY+DckA==
        """)

    private static let deepFile = decode("""
        ZkxhQ4AAACIQABAAAAAAAAAAC7gDcAAAAAAAAAAAAAAAAAAAAAAAAAAA//h6HAABKzwUL/slLI0WSdhEatpdmbKFIgI8vWw6plGlpzDAjqNRI171beZI7LCPJ8NXR4gdX0s+LTiKANmG8bcA
        ADhvAAAAAAOzxvh7pFGspEnDjoapS95G9FIqARqI9mpmy7Z5HMN1vvyqofTAs+Hm3I2vUq79lbkYu4AAAAAD7qgAAMy7ChpYdCgYAxM55WFMq9IVf064TpqIsDWPYNVAeLDtUK3xW9CGMB0S
        MvFSUTRRu5RQMhiAAAAHj8f6dFds1DzWZBXcBt0andEE4jxiPDMUf6Q6rBZkKzxN3JEUnQz6ZRcsMJSDtCwMI3QLvCe4BU5oAACrvYyBiBqHmYKYgO6UTZMYiWyLG4A7hk6JQYKnmFiL/Ylt
        jEyMkY3LjuaAPYsAhuiSQ4RNkRYAAEoPABdh04UUSvI6UWNwo1LXk78w5xAuL5hSmUWL95qGi5uCEYKhhviM+J5dpTKOE4PxlCuniLKhsaIAAAAx3dR0cZVxNpKIcvYRBvEJUtHzcFToduuX
        CvW6kjmz4jSLkOqyhFRfMHHS/9Es8Ezx17L6ks6gMisAAAL92ndebAaJCjCqlB5j2hauFXpOxqWidF4MSld2OXKX+tLukeJoxk5KIB4izi8SDpIjTk1+uOAAA18cAF6OzTo6aVQrOhzysSeu
        2t6YZ2GWxJQwmB/Su6p7z4iWm0MKEAyWWFzWOfW3ac3DMThOCyAAAAAAAAHhEDJnSz60T4Ni2+2xLOZ5e6ql0Waje24CpLx8OEZQmmJPR46GrwCispYpuvNSMO687bgABu8QAAAAAAJpbAxZ
        URTBr43SbpRDIh5rxH3btlbk57jQVLQRgIYhFZCKpHKK4hpBwxQwAD8rzAlB8IcyQLNekYBwNvDj0wjyLBAWMRgQYDDoUSWyY3FYUXUQWlOOdaCUbnArABdVwAAACryIfyg6WAUpbxndKEHY
        Z0ny2cOJIdkRyI64scgZeTwZXYl32TaoXikOGNnQAArQ0AAEH9zY7Hm8V6SlRSbNHWS0PFGNH1RnjCwcxG1pdHhs7+yspBeUysS/3B48CbAAAAYh4AKaIiKGD+pJhk4yFAprBoYKQ7ZrbmwK
        R6JDrgjeUt57KhmeNE5QMidGFY4KSAAAAAEJY5/XC8MakwYlAPEcSRVPFrEtSy1RMwdcOWqDU10fwyU/QUkpoxNzKkkGCAKs2AAAALbojJeIFYBHhgyILIaxgUGHroiPhzSKPowngM+FlqG5
        sHqOi4+DhzefnonHAAHIPgAARhjBX8y/Sh7GqUKyS17PFE5WxgZGPcGGTexLaMTbzTlMksVpS8dU1sUxRHoAAABAqQA8rijnYmckZSUY4Tomr6dp5D9teqlnYhhiuKbcqN7gWKNSIKLkSiMW
        ZvTofgAAAAAobFqytDHUoHK+Uko0LlPvsUKQLlB7Eq9xVxG20ZeTXvE70jCyw9H+cA+wt8B5AQAAAB4yUYt0MFOy8Q1zCRGG8ylT/PBtkFGRVdFccCJSOdBtdKwzZtEyUuD0lJME4AAjCcAA
        DAJazXoPyCnJzBoC6AnqAfnSSWUYbGgaSPhIZJjJeT6JOVhDiIjJ1Tnc6GwQAAATxcAGb4USXTX0/TythK9M5jR4LFBdF+VlvJD05cTc/G2MPgR/9F3snpVA3U4UmrgAAAAMQtIlzo/uNjJJ
        YhFGVN47ykKWhUovxpS204qKLi9KHOIDiheOf66IcjWiYwQf2wAAAAPOCn5Ws4h8yA==
        """)
}
