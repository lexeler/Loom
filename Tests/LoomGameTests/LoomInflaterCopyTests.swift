import LoomWireBytes
import XCTest

final class LoomInflaterCopyTests: XCTestCase {
    private struct FixedWriter {
        private(set) var bytes: [UInt8] = []
        private var used = 8

        init(isLast: Bool = true) { bits(isLast ? 0b011 : 0b010, 3) }

        mutating func bits(_ value: Int, _ count: Int) {
            for index in 0..<count {
                if used == 8 {
                    bytes.append(0)
                    used = 0
                }
                if value >> index & 1 == 1 { bytes[bytes.count - 1] |= 1 << UInt8(used) }
                used += 1
            }
        }

        private mutating func code(_ value: Int, _ count: Int) {
            for index in (0..<count).reversed() { bits(value >> index & 1, 1) }
        }

        mutating func symbol(_ value: Int) {
            switch value {
            case ..<144: code(0x30 + value, 8)
            case ..<256: code(0x190 + value - 144, 9)
            case ..<280: code(value - 256, 7)
            default: code(0xC0 + value - 280, 8)
            }
        }

        mutating func copy(lengthCode: Int, extra: Int, extraBits: Int, distance: Int) {
            symbol(lengthCode)
            bits(extra, extraBits)
            var base = 1, index = 0
            while true {
                let more = max(0, index / 2 - 1)
                if distance < base + 1 << more {
                    code(index, 5)
                    return bits(distance - base, more)
                }
                base += 1 << more
                index += 1
            }
        }
    }

    func testCopiesOfEveryDistanceMatchAPlainCopy() {
        var random: UInt64 = 7
        func next(_ limit: Int) -> Int {
            random = random &* 6364136223846793005 &+ 1442695040888963407
            return Int(random >> 33) % limit
        }
        let lengths = [(257, 3, 0), (260, 6, 0), (262, 8, 0), (263, 9, 0), (264, 10, 0), (265, 11, 1), (273, 35, 3), (284, 227, 5), (285, 258, 0)]
        for round in 0..<20 {
            var writer = FixedWriter()
            var expected: [UInt8] = []
            for step in 0..<1500 {
                if step < 20 || next(3) == 0 {
                    let byte = UInt8(next(256))
                    writer.symbol(Int(byte))
                    expected.append(byte)
                } else {
                    let (code, base, extraBits) = lengths[next(lengths.count)]
                    let extra = next(1 << extraBits - (code == 284 ? 1 : 0))
                    let distance = 1 + next(min(expected.count, next(2) == 0 ? 20 : 32768))
                    writer.copy(lengthCode: code, extra: extra, extraBits: extraBits, distance: distance)
                    for _ in 0..<(base + extra) { expected.append(expected[expected.count - distance]) }
                }
            }
            writer.symbol(256)
            let whole = [UInt8](repeating: 9, count: round % 9) + writer.bytes
            XCTAssertEqual(LoomInflater.raw(whole[(round % 9)...], expected: expected.count), expected)
            XCTAssertNil(LoomInflater.raw(writer.bytes[...], expected: expected.count - 1))
            XCTAssertNil(LoomInflater.raw(writer.bytes.dropLast(), expected: expected.count))
        }
    }

    func testLongCopiesThatEndNearTheLimit() {
        for distance in 1...20 {
            for rest in 0..<12 {
                var writer = FixedWriter(isLast: false)
                var expected = (0..<20).map { UInt8($0 + 1) }
                for byte in expected { writer.symbol(Int(byte)) }
                writer.copy(lengthCode: 285, extra: 0, extraBits: 0, distance: distance)
                for _ in 0..<258 { expected.append(expected[expected.count - distance]) }
                for byte in 0..<rest {
                    writer.symbol(byte)
                    expected.append(UInt8(byte))
                }
                for block in 1...20 {
                    writer.symbol(256)
                    writer.bits(block == 20 ? 0b011 : 0b010, 3)
                }
                writer.symbol(256)
                XCTAssertEqual(LoomInflater.raw(writer.bytes[...], expected: expected.count), expected, "distance \(distance), \(rest) bytes left")
                XCTAssertNil(LoomInflater.raw(writer.bytes[...], expected: expected.count - 1))
            }
        }
    }

    func testChecksumsMatchOneByteAtATime() {
        let bytes = (0..<70_000).map { (index: Int) -> UInt8 in index > 40_000 ? 255 : UInt8(truncatingIfNeeded: index &* index >> 3) }
        for range in (0..<34).map({ $0..<($0 * 2 + 5) }) + [0..<0, 0..<bytes.count, 3..<69_990, 40_001..<bytes.count] {
            var low: UInt32 = 1, high: UInt32 = 0, crc = ~UInt32(0)
            for byte in bytes[range] {
                low = (low + UInt32(byte)) % 65521
                high = (high + low) % 65521
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = crc & 1 == 1 ? 0xEDB8_8320 ^ crc >> 1 : crc >> 1 }
            }
            XCTAssertEqual(LoomInflater.adler32(Array(bytes[range])), high << 16 | low)
            XCTAssertEqual(LoomInflater.crc32(bytes[range]), ~crc)
            XCTAssertEqual(LoomInflater.crc32(bytes, range), ~crc)
        }
        XCTAssertEqual(LoomInflater.crc32(Array("123456789".utf8)[...]), 0xCBF4_3926)
    }
}
