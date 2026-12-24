import Foundation
import XCTest
@testable import LoomWireBytes

final class WireWordsTests: XCTestCase {
    private var seed: UInt64 = 0x9E37_79B9_7F4A_7C15

    private func random() -> UInt64 {
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        return seed
    }

    private func oneByteAtATime<Word: FixedWidthInteger & UnsignedInteger>(_ words: [Word]) -> [UInt8] {
        words.flatMap { word in (0..<MemoryLayout<Word>.size).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } }
    }

    private func check<Element, Word: FixedWidthInteger & UnsignedInteger>(
        _ values: [Element], _ append: ([Element], inout Data) -> Void, _ word: (Element) -> Word, line: UInt = #line
    ) {
        let expected = oneByteAtATime(values.map(word))
        let content: [UInt8] = [7, 0, 255, 1, 128]
        for start in [Data(), Data(content), Data([9, 9, 9] + content).dropFirst(3)] {
            var data = start
            append(values, &data)
            XCTAssertEqual([UInt8](data), [UInt8](start) + expected, "\(values.count) values", line: line)
            append(values, &data)
            XCTAssertEqual([UInt8](data), [UInt8](start) + expected + expected, "\(values.count) values twice", line: line)
            XCTAssertEqual(start.count, start.isEmpty ? 0 : content.count, line: line)
        }
        XCTAssertEqual(LoomWireBytes.fallbackBytes(values, convert: word), expected, "\(values.count) values", line: line)
    }

    func testWordsAreWrittenInLittleEndianOrderAfterTheContent() {
        for count in Array(0...17) + [255, 1024, 4099] {
            let bits = (0..<count).map { _ in UInt32(truncatingIfNeeded: random()) }
            check(bits, { LoomWireBytes.appendWords($0, to: &$1) }, { $0 })
            check(bits.map { UInt16(truncatingIfNeeded: $0) }, { LoomWireBytes.appendWords($0, to: &$1) }, { $0 })
            check(bits.map { Float(bitPattern: $0) }, { LoomWireBytes.appendWords($0, to: &$1) }, { $0.bitPattern })
        }
        check([0, -0.0, 1, -1.5, .infinity, .nan, .leastNonzeroMagnitude], { LoomWireBytes.appendWords($0, to: &$1) }, { $0.bitPattern })
    }

    func testWrittenWordsAreReadBack() {
        let words = (0..<300).map { _ in UInt32(truncatingIfNeeded: random()) }
        var data = Data([1, 2, 3])
        LoomWireBytes.appendWords(words, to: &data)
        XCTAssertEqual(LoomWireBytes.words32(data, in: 3..<data.count), words)
        XCTAssertEqual(LoomWireBytes.fallbackWords(data, in: 3..<data.count, as: UInt32.self) { $0 }, words)
    }

    func testTextIsRefusedExactlyWhenItsBytesWouldChange() {
        func check(_ bytes: [UInt8]) {
            for data in [Data(bytes), Data([65, 200] + bytes + [66]).dropFirst(2).dropLast()] {
                let decoded = String(decoding: bytes, as: UTF8.self)
                XCTAssertEqual(LoomWireBytes.text(data).map { [UInt8]($0.utf8) }, [UInt8](decoded.utf8) == bytes ? bytes : nil, "\(bytes)")
            }
        }
        let pieces: [[UInt8]] = [Array("hand.left".utf8), Array("рука".utf8), Array("🦆".utf8), [0], [0xEF, 0xBB, 0xBF], [0xEF, 0xBF, 0xBD],
                                 [0xF0, 0x9F, 0xA6], [0xE2, 0x82], [0xC3], [0x80], [0xFF], [0xED, 0xA0, 0x80], [0xC0, 0xAF]]
        check([])
        pieces.forEach(check)
        XCTAssertNil(LoomWireBytes.text(Data([0xF0, 0x9F, 0xA6])))
        XCTAssertEqual(LoomWireBytes.text(Data([0xEF, 0xBB, 0xBF, 65]))?.utf8.count, 4)
        for _ in 0..<2000 { check((0..<random() % 5).flatMap { _ in pieces[Int(random() % UInt64(pieces.count))] }) }
    }
}
