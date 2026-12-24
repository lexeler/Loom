import Foundation
import XCTest
@testable import LoomWireBytes

final class LoomZstandardTests: XCTestCase {
    private let frames: [(size: Int, checksum: UInt32, text: String)] = [
        (170, 0x12F46173, "KLUv/aSqAAAATAAAFQIeAVQSAg0KrAAAKTUFCJBizsXLHFdgovpwi5xc2QUBCwIASxPID94="),
        (57, 0x00FC39C7, "KLUv/YRWOQAAAMwAAPEaBqBggmbB8ndgTKDDAQIBgRSkQEMgoIQxAAB9fX0aGhrxLr/N"),
        (75, 0xD3D04687, "KLUv/cRASwAAAAAAAAAEAQAZVA0gQBIZH6YAfAAIIBSEyMENyUJXqAEQAHMBMECwrnUAABBL7AT8PEEMYBcgA7wChrwdlw=="),
        (31, 0x244BFCCB, "KLUv/SQfRAAACK8BVAECCwQIAABqeQAA2SgurLscp3I2hXt8iqnfYCkilQ=="),
        (396, 0xDB5E77C0, "KLUv/UQFjAAkAAClAtoAFQIAYkIHjhEREREREREQSu+34/ix8bEk7GTc9xoTL2rjwgEDqNQqgFWB/+cfE1BgoH8U4P//f1oFsOofTJWXHAghD0AC6/YfPw=="),
        (2031, 0xFA0729DA, "KLUv/WTvBns/AJDAP9iw"),
        (215, 0x58ADF296, "KLUv/eTXAAAAAAAAAAAAACQCAEYEChOwJRkO+AiHYRgGoA9ANUmS5BQ/AwAEAAMAN/8fz25WB/vOnz+jdwMCqBTgfwIG3H8TGJh/FKCAAX//AfQDgCFADQEAg8cF//udYW0JO7/WLdeX4b//H/7XvTv5eAEBXBYFdgACE8KyhQ=="),
        (203, 0xF09BEF1D, "KLUv/cRQywAAAAAAAABkAQDqA4gAD8AlHf+u/x+4ulTxqwPFLAMAAwADAF//B/vfDf/zC+X+BwFUFgQPjFIAANR9AQDeAgAJABOwJRkOgMOw4+AwTKcOw9RDklRoAgADAAMA/XezFzn3zQH/AwFUFAAoRsqDOfQ="),
        (198, 0xC3F66C76, "KLUv/YRbxgAAAJwBALQCPH3YIle7AEhtkNaz/01LvDM+Q9YS0a6xUO0tcpAl/HDtJYTV3hHiVYLTvwFUFgIllAIDAEhKAAAoAAAACQAAgCm53jY="),
        (165, 0x97DA14E4, "KLUv/YQFpQAAAFwBAFJDBAnwGQM/0S/FDwr////v//3/BqhgmkWLBxB6dwdwwpceFBgUay8U8IbVAADXQwQDAAMAAwD//wH//wH/Kx/7fwFUCgUILTX8TYM="),
        (272, 0x0C844711, "KLUv/YQcEAEAAAAAAAAAAAQCAI4KQAoACeDpaNGqEQBwPgYABgAHAO///+/7P//9t///P9v3/4/bfwfv9///3n8CKBOwgf8UMGD+AxIAyglgIAX1AACLBVAAAwADAAQA//9///9/9x3/B3/f/wEBVAAGAkZGbu7p"),
        (208, 0xF116D5F2, "KLUv/eTQAAAAAAAAAJQBANYDChOgpSDpo/7/2ev+f16s/+8bd2hUAwAEAAMAd/8H+3DoDs9/HolecwEBVBgEAP0B7QEAbwbABgAFAAUABgBfN+Pr6d9c/9UOCeutj5ej3zjW9RcCqBTgfwIGfP8BE7CB/xSAgAH//89/NrIuABgCBKpZ2gE="),
        (482, 0xC3C5FB4F, "KLUv/cQu4gEAAAAAAADlBQAJp4CPqOAPIMQYpHIPcNsaRuSDxE0HSWGxwgBM4dtfbVcYRSQKpgKl4CM6AglyxdvhEuzGGyzygiQtTHAGYQ/OaX0vycfXj38Ew11kcB5O+d+658p3hnBsMMfoIVoNXTjuzA0Q7CmZmYEf9WoXgSfb03XEGZC2IAYOgCN71BD6JvaJTgZbc7bksfUAjPWijbtwsiADUW4yqZb1qdEt3KHQ1ANNsCZzKQLcnh0t7hy5iXFh9EhgsVAxBpBLAeyV31c="),
        (42580, 0x2A65BA58, "KLUv/eRUpgAAAAAAADUBAN1CCqkCqBSAgAH///sfE1Bg4PsHFOD//38DBvAfcUm0Lf4AMAAQnVuy3g=="),
    ]
    private let cells: [UInt8] = (0..<96).map { $0 % 4 == 0 ? UInt8(truncatingIfNeeded: $0 * $0 / 16) : 0 }
    private let cellsFrame = "KLUv/QRorQEAAkYMF8CnNdB779Yz/27N37a1sn8YDMNDKHYKV1+O/F5cOPsrT378bpz48ODA29fT0c/NBwB9prF0"

    private func bytes(_ text: String) throws -> [UInt8] { [UInt8](try XCTUnwrap(Data(base64Encoded: text))) }

    private func unpack(_ input: [UInt8], _ expected: Int) -> [UInt8]? { LoomZstandard.frames(input[...], expected: expected) }

    private func little(_ value: Int, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }

    private func block(_ kind: Int, _ size: Int, _ content: [UInt8], isLast: Bool = true) -> [UInt8] {
        little(size << 3 | kind << 1 | (isLast ? 1 : 0), 3) + content
    }

    private func compressed(_ content: [UInt8], isLast: Bool = true) -> [UInt8] { block(2, content.count, content, isLast: isLast) }

    private func frame(descriptor: UInt8 = 0, header: [UInt8] = [0x58], _ blocks: [UInt8]) -> [UInt8] {
        [0x28, 0xB5, 0x2F, 0xFD, descriptor] + header + blocks
    }

    func testReadsEveryKindOfBlock() throws {
        for (size, checksum, text) in frames {
            XCTAssertEqual(LoomInflater.crc32(try XCTUnwrap(unpack(try bytes(text), size), text)[...]), checksum, text)
        }
        XCTAssertEqual(unpack(try bytes(cellsFrame), 96), cells)
    }

    func testReadsASliceOfALargerFile() throws {
        let input = try [1, 2, 3] + bytes(cellsFrame) + [4, 5]
        XCTAssertEqual(LoomZstandard.frames(input[3..<(input.count - 2)], expected: 96), cells)
    }

    func testJoinsFramesAndSkipsUserData() throws {
        let note = little(0x184D_2A50, 4) + little(5, 4) + Array("hello".utf8)
        let empty = little(0x184D_2A5F, 4) + little(0, 4)
        let input = try bytes(cellsFrame)
        XCTAssertEqual(unpack(note + input + empty + input + note, 192), cells + cells)
        XCTAssertEqual(unpack(note, 0), [])
        XCTAssertNil(unpack(note.dropLast(), 0))
        XCTAssertNil(unpack([], 0))
    }

    func testReadsLongLiteralHeaders() {
        let literals = (0..<5000).map { UInt8(truncatingIfNeeded: $0 * 7) }
        XCTAssertEqual(unpack(frame(compressed(little(5000 << 4 | 3 << 2, 3) + literals + [0])), 5000), literals)
        XCTAssertEqual(unpack(frame(compressed(little(5000 << 4 | 3 << 2 | 1, 3) + [9, 0])), 5000), [UInt8](repeating: 9, count: 5000))
    }

    func testMatchesTheHashOfTheSpecification() {
        XCTAssertEqual(XXHash64.digest([], 0..<0), 0xEF46_DB37_51D8_E999)
        XCTAssertEqual(XXHash64.digest(Array("abc".utf8), 0..<3), 0x44BC_2CF5_AD77_0999)
        XCTAssertEqual(XXHash64.digest(Array("xNobody inspects the spammish repetition".utf8), 1..<40), 0xFBCE_A83C_8A37_8BF1)
    }

    func testRefusesOtherSizesTruncationAndTrailingBytes() throws {
        for (size, _, text) in frames {
            let input = try bytes(text)
            for other in [-1, 0, size - 1, size + 1, Int.max] { XCTAssertNil(unpack(input, other), text) }
            for length in 0..<input.count { XCTAssertNil(unpack(Array(input[..<length]), size), text) }
            XCTAssertNil(unpack(input + [0], size), text)
        }
    }

    func testDamageNeverChangesTheContentUnnoticedOnASmallStack() throws {
        let samples = try frames.filter { $0.size < 1000 }.map { (size: $0.size, checksum: $0.checksum, input: try bytes($0.text)) }
        let isDone = expectation(description: "every damaged frame is read")
        let worker = Thread {
            for (size, checksum, input) in samples {
                for index in input.indices {
                    for bit in 0..<8 {
                        var damaged = input
                        damaged[index] ^= 1 << bit
                        guard let output = LoomZstandard.frames(damaged[...], expected: size) else { continue }
                        XCTAssertEqual(LoomInflater.crc32(output[...]), checksum, "byte \(index) bit \(bit) of \(size)")
                    }
                }
            }
            isDone.fulfill()
        }
        worker.stackSize = 512 << 10
        worker.start()
        wait(for: [isDone], timeout: 60)
    }

    func testStatedSizesDoNotReplaceTheRealSize() {
        let content = [UInt8](repeating: 7, count: 400)
        let blocks = block(1, 400, [7])
        XCTAssertEqual(unpack(frame(blocks), 400), content)
        for (descriptor, width) in [(UInt8(0x40), 2), (0x80, 4), (0xC0, 8)] {
            for stated in [256, 399, 400, 401, 65_791] {
                let header = [0x58] + little(width == 2 ? stated - 256 : stated, width)
                for expected in Set([400, stated]) {
                    XCTAssertEqual(unpack(frame(descriptor: descriptor, header: header, blocks), expected), stated == 400 ? content : nil, "\(width) bytes state \(stated)")
                }
            }
        }
        for stated in [1 << 60, .max, -1] {
            let input = frame(descriptor: 0xE0, header: little(stated, 8), blocks)
            for expected in [400, stated] { XCTAssertNil(unpack(input, expected)) }
        }
    }

    func testSmallFilesUnpackToExactlyTheExpectedSize() {
        let window = 1 << 17
        let repeated = block(1, window, [5], isLast: false)
        let matched = compressed([1 << 3, 6, 1, 0x54, 1, 0, 52, 0xFC, 0xFF, 1], isLast: false)
        for (part, byte) in [(repeated, UInt8(5)), (matched, 6)] {
            let input = frame([UInt8](repeatElement(part, count: 63).joined()) + block(0, 0, []))
            XCTAssertLessThan(input.count, 1024)
            XCTAssertEqual(unpack(input, 63 * window), [UInt8](repeating: byte, count: 63 * window))
            for expected in [0, window, 63 * window - 1, 63 * window + 1] { XCTAssertNil(unpack(input, expected)) }
        }
        XCTAssertNil(unpack(frame(compressed([1 << 3, 6, 1, 0x54, 1, 0, 52, 0xFD, 0xFF, 1])), window + 1))
    }

    func testReservesMemoryForRealDataOnly() {
        let expected = 1 << 34
        let filler = little(0x184D_2A50, 4) + little(1 << 19, 4) + [UInt8](repeating: 0, count: 1 << 19)
        let short = block(1, 4, [0])
        for start in [frame(short), frame(descriptor: 0xC0, header: [0x58] + little(expected, 8), short), frame([]), []] {
            XCTAssertNil(unpack(start + filler, expected))
        }
    }

    func testReadsManySmallFramesAndSkippedOnes() throws {
        let skipped: [UInt8] = little(0x184D_2A5A, 4) + little(1, 4) + [9]
        let part = try bytes(cellsFrame) + skipped + frame(block(0, 0, []))
        let input = [UInt8](repeatElement(part, count: 500).joined())
        XCTAssertEqual(unpack(input, 500 * 96), [UInt8](repeatElement(cells, count: 500).joined()))
        for expected in [499 * 96, 500 * 96 - 1, 500 * 96 + 1] { XCTAssertNil(unpack(input, expected)) }
        for size in [2, 1 << 31, 0xFFFF_FFFF] { XCTAssertNil(unpack(little(0x184D_2A50, 4) + little(size, 4) + [0], 0)) }
    }

    func testRefusesWhatTheSpecificationForbids() {
        let zeros = block(1, 4, [0])
        XCTAssertEqual(unpack(frame(zeros), 4), [0, 0, 0, 0])
        XCTAssertEqual(unpack(frame(descriptor: 0x01, header: [0x58, 0], zeros), 4), [0, 0, 0, 0])
        let cases: [(String, [UInt8], Int)] = [
            ("reserved header bit", frame(descriptor: 0x08, zeros), 4),
            ("dictionary", frame(descriptor: 0x01, header: [0x58, 7], zeros), 4),
            ("other magic number", [0x27] + frame(zeros).dropFirst(), 4),
            ("wrong content size", frame(descriptor: 0x20, header: [5], zeros), 4),
            ("reserved block", frame(block(3, 4, [0])), 4),
            ("block above the window", frame(header: [0], block(1, 1025, [0])), 1025),
            ("block above 128 KB", frame(block(1, 131_073, [0])), 131_073),
            ("literals above the window", frame(header: [0], compressed(little(1025 << 4 | 3 << 2 | 1, 3) + [9, 0])), 1025),
            ("no sequence count", frame(compressed([1 << 3, 65])), 1),
            ("bytes after zero sequences", frame(compressed([1 << 3, 65, 0, 0])), 1),
            ("no tree to repeat", frame(compressed([0x13, 0x40, 0, 1, 0])), 1),
            ("no tables to repeat", frame(compressed([1 << 3, 65, 1, 0xFC, 1])), 4),
            ("reserved sequence bits", frame(compressed([1 << 3, 65, 1, 0x55, 1, 0, 0, 1])), 4),
            ("length code above the last", frame(compressed([1 << 3, 65, 1, 0x54, 36, 0, 0, 1])), 4),
            ("offset before the frame", frame(compressed([1 << 3, 65, 1, 0x54, 1, 2, 0, 5])), 4),
            ("offset of zero", frame(compressed([0, 1, 0x54, 0, 1, 0, 3])), 3)
        ]
        for (name, input, size) in cases { XCTAssertNil(unpack(input, size), name) }
        XCTAssertEqual(unpack(frame(compressed([1 << 3, 65, 1, 0x54, 1, 0, 0, 1])), 4), [65, 65, 65, 65])
    }
}
