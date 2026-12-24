import Foundation
import LoomWireBytes
import XCTest

final class WireWordsTests: XCTestCase {
    private func words(_ bytes: ArraySlice<UInt8>, _ width: Int) -> [UInt32] {
        stride(from: bytes.startIndex, to: bytes.endIndex, by: width).map { start in
            (0..<width).reduce(0) { $0 | UInt32(bytes[start + $1]) << UInt32(8 * $1) }
        }
    }

    func testWordsOfEveryLengthFromEveryOffset() {
        var seed: UInt64 = 0x9e37_79b9_7f4a_7c15
        let bytes = (0..<240).map { _ -> UInt8 in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return UInt8(truncatingIfNeeded: seed >> 56)
        }
        for offset in 0..<9 {
            let data = Data(bytes).dropFirst(offset)
            for length in stride(from: 0, through: 200, by: 2) {
                let range = (offset + 3)..<(offset + 3 + length)
                XCTAssertEqual(LoomWireBytes.words16(data, in: range).map(UInt32.init), words(bytes[range], 2), "\(offset) \(length)")
                guard length % 4 == 0 else { continue }
                let expected = words(bytes[range], 4)
                XCTAssertEqual(LoomWireBytes.words32(data, in: range), expected, "\(offset) \(length)")
                XCTAssertEqual(LoomWireBytes.floats(data, in: range).map(\.bitPattern), expected, "\(offset) \(length)")
                XCTAssertEqual(LoomWireBytes.signedWords32(data[range]).map { UInt32(bitPattern: $0) }, expected, "\(offset) \(length)")
            }
        }
    }
}
