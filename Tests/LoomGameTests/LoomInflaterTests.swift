import Foundation
import LoomWireBytes
import XCTest
import LoomTiledImport

final class LoomInflaterTests: XCTestCase {
    private let cells: [UInt8] = (0..<96).map { (index: Int) -> UInt8 in index % 4 == 0 ? UInt8(truncatingIfNeeded: index * index / 16) : 0 }
    private let stored = "eAEBYACf/wAAAAABAAAABAAAAAkAAAAQAAAAGQAAACQAAAAxAAAAQAAAAFEAAABkAAAAeQAAAJAAAACpAAAAxAAAAOEAAAAAAAAAIQAAAEQAAABpAAAAkAAAALkAAADkAAAAEQAAABuvB+U="
    private let fixed = "eAFjYGBgYARiFiDmBGIBIJYEYhUgNgRiByAOBOIUIK4E4glAvBKIjwDxQwYIUARiFyDOhMrvBOInQCwIxAAbrwfl"
    private let dynamic = "eAEFwTERgCAAAMD3jsVNR0fuLEADBgvQgcUItqAGEdwp4p1B+IcFASs2HDiRkFFQ8aChY+ADRFy40fDix44JG68H5Q=="
    private let zeros = "eNpjYBgFo2AUDHcAAAPoAAE="
    private let longCodes = "eAHt7gGCJEmSJEm+DZBY1Dyyevb/z7mPHCCxqHlk9exq977f37///vd//+//0+59v79///3v//7f//f//wft3vf7+/ff//7v//1/////A+3e9/v799///u///X////8HtHvf7+/ff//7v//3//3/+/8BITY8Xw=="

    private func tiledCells(_ stream: [UInt8], _ count: Int) -> [UInt32]? {
        let map = """
        {"width":\(count),"height":1,"tilewidth":8,"tileheight":8,"layers":[{"type":"tilelayer","encoding":"base64","compression":"zlib","data":"\(Data(stream).base64EncodedString())"}]}
        """
        return (try? LoomTiled.parse(map))?.layers[0].gids
    }

    private func bytes(_ text: String) throws -> [UInt8] { [UInt8](try XCTUnwrap(Data(base64Encoded: text))) }

    func testReadsStoredFixedAndDynamicBlocks() throws {
        for text in [stored, fixed, dynamic] {
            XCTAssertEqual(LoomInflater.zlib(try bytes(text), expected: 96), cells)
        }
    }

    func testRepeatsThatOverlapTheirSource() throws {
        XCTAssertEqual(LoomInflater.zlib(try bytes(zeros), expected: 1000), [UInt8](repeating: 0, count: 1000))
    }

    func testRejectsOtherSizesTruncationAndTrailingBytes() throws {
        for text in [stored, fixed, dynamic] {
            let stream = try bytes(text)
            for expected in [-1, 0, 95, 97, Int.max] { XCTAssertNil(LoomInflater.zlib(stream, expected: expected)) }
            for length in 0..<stream.count { XCTAssertNil(LoomInflater.zlib([UInt8](stream.prefix(length)), expected: 96)) }
            XCTAssertNil(LoomInflater.zlib(stream + [0], expected: 96))
        }
    }

    func testRejectsBrokenCodesAndDistances() {
        for body: [UInt8] in [[0x07], [0x01, 1, 0, 0, 0, 7], [0x03, 0x02, 0x00, 0x00], [0xFD, 0xFF, 0xFF, 0xFF], [0x05, 0, 0, 0, 0, 0, 0, 0, 0, 0]] {
            XCTAssertNil(LoomInflater.raw(body[...], expected: 4), "\(body)")
        }
    }

    func testABlockWithoutDistancesCannotUseTheCodesOfTheBlockBefore() {
        var stream: [UInt8] = [0x0C, 0xE0, 0x01, 0x09, 0x00, 0x00, 0x00, 0x80, 0x20, 0x6C, 0xF3, 0xFF, 0xA9, 0xD2, 0x6A,
                               0x00, 0x0F, 0x48, 0x00, 0x00, 0x00, 0x00, 0x04, 0x61, 0x9B, 0xFF, 0x4F, 0x95, 0x16]
        XCTAssertEqual(LoomInflater.raw(stream[...], expected: 8), [UInt8](repeating: 65, count: 8))
        stream[27] = 0x15
        XCTAssertNil(LoomInflater.raw(stream[...], expected: 8))
    }

    func testDamagedStreamsGetTheSameAnswerFromTheSystemLibrary() throws {
        for text in [stored, fixed, dynamic, zeros] {
            let stream = try bytes(text)
            let expected = text == zeros ? 1000 : 96
            for index in stream.indices {
                for bit in 0..<8 {
                    var damaged = stream
                    damaged[index] ^= 1 << bit
                    XCTAssertEqual(LoomInflater.zlib(damaged, expected: expected).map { LoomWireBytes.words32(Data($0), in: 0..<$0.count) }, tiledCells(damaged, expected / 4), "byte \(index) bit \(bit)")
                }
            }
        }
    }

    func testDamagedStreamsGetTheAnswersRecordedFromZlib() throws {
        let recorded: [(text: String, expected: Int, harmless: Set<Int>, answers: UInt32)] = [
            (stored, 96, [19, 20, 21, 22, 23], 0x6EF0_E244),
            (fixed, 96, [495], 0x85A7_2BA8),
            (dynamic, 96, [294, 298, 500, 501, 502, 503], 0x5760_F331),
            (zeros, 1000, [47, 59, 60, 72, 73, 88, 89, 90, 91, 99, 100, 101, 102, 103], 0x7F07_038B),
            (longCodes, 1102, [906, 907, 908, 909, 910, 911], 0x547D_B337),
        ]
        for (text, expected, harmless, recordedAnswers) in recorded {
            let stream = try bytes(text)
            let whole = try XCTUnwrap(LoomInflater.zlib(stream, expected: expected))
            var answers: [UInt8] = []
            for bit in 0..<(stream.count * 8) {
                var damaged = stream
                damaged[bit / 8] ^= 1 << (bit % 8)
                XCTAssertEqual(LoomInflater.zlib(damaged, expected: expected), harmless.contains(bit) ? whole : nil, "bit \(bit)")
                let output = LoomInflater.raw(damaged[2..<(damaged.count - 4)], expected: expected)
                answers += output.map { [1] + $0 } ?? [0]
            }
            XCTAssertEqual(LoomInflater.crc32(answers[...]), recordedAnswers, "raw answers for \(text)")
        }
    }

    func testReadsEmptyStreamsAndRejectsDamagedEmptyStreams() {
        let emptyFixed: [UInt8] = [0x03, 0x00]
        let emptyStored: [UInt8] = [0x01, 0x00, 0x00, 0xff, 0xff]
        for body in [emptyFixed, emptyStored] {
            XCTAssertEqual(LoomInflater.raw(body[...], expected: 0), [])
            XCTAssertNil(LoomInflater.raw(body[...], expected: 1))
            XCTAssertNil(LoomInflater.raw(body[...], expected: -1))
            XCTAssertNil(LoomInflater.raw((body + [0])[...], expected: 0))
            XCTAssertNil(LoomInflater.raw(body.dropLast(), expected: 0))
        }
        XCTAssertNil(LoomInflater.raw([UInt8]()[...], expected: 0))
        let emptyZlib: [UInt8] = [0x78, 0x01, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]
        XCTAssertEqual(LoomInflater.zlib(emptyZlib, expected: 0), [])
        XCTAssertNil(LoomInflater.zlib(emptyZlib, expected: 1))
        XCTAssertNil(LoomInflater.zlib(emptyZlib, expected: -1))
        XCTAssertNil(LoomInflater.zlib([0x78, 0x01, 0x03, 0x00, 0x00, 0x00, 0x00, 0x02], expected: 0))
        XCTAssertNil(LoomInflater.zlib(emptyZlib + [0], expected: 0))
    }

    func testChecksums() {
        let digits = Array("123456789".utf8)
        XCTAssertEqual(LoomInflater.crc32(digits[...]), 0xCBF4_3926)
        XCTAssertEqual(LoomInflater.adler32(digits), 0x091E_01DE)
        XCTAssertEqual(LoomInflater.adler32([]), 1)
        let long = (0..<6000).map { UInt8(truncatingIfNeeded: $0 * $0 / 16) }
        XCTAssertEqual(LoomInflater.crc32(long[...]), 0xD941_FDF9)
        XCTAssertEqual(LoomInflater.adler32(long), 0x9B95_333C)
    }
}
