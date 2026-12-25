import XCTest
@testable import LoomGLTF

final class GLTFBC7Tests: XCTestCase {
    func testRandomBlocksOfEveryModeKeepTheirPixels() {
        let digests: [UInt64] = [
            0x2F02_6B88_5241_9DDB, 0x5A39_2EE1_5722_C8B7, 0x25EB_9982_40D2_AC4A, 0x4138_BC49_ECEF_0B6C,
            0xC625_4261_B085_2A32, 0xE92C_70AD_E92A_722D, 0x39BF_9982_AFE3_8785, 0x59F3_502D_9D41_2173,
        ]
        for (mode, expected) in digests.enumerated() {
            var noise: UInt64 = 88_172_645_463_325_252, pixels = [UInt32](repeating: 0, count: 16), digest: UInt64 = 0xCBF2_9CE4_8422_2325
            for _ in 0..<512 {
                var bytes = [UInt8]()
                for _ in 0..<16 {
                    noise ^= noise << 13
                    noise ^= noise >> 7
                    noise ^= noise << 17
                    bytes.append(UInt8(truncatingIfNeeded: noise >> 24))
                }
                bytes[0] = bytes[0] & ~UInt8(truncatingIfNeeded: 2 << mode - 1) | 1 << UInt8(mode)
                XCTAssertTrue(GLTFBC7.decode(bytes, at: 0, into: &pixels, start: 0, stride: 4))
                for pixel in pixels { digest = (digest ^ UInt64(pixel)) &* 0x100_0000_01B3 }
            }
            XCTAssertEqual(digest, expected, "mode \(mode)")
        }
    }

    func testWeightsOfOneLineAreTheOnesOfTheFormat() {
        var bytes = [UInt8](repeating: 0, count: 16), pixels = [UInt32](repeating: 0, count: 16)
        func set(_ bit: Int, _ count: Int, _ value: Int) {
            for index in 0..<count where value >> index & 1 == 1 { bytes[(bit + index) / 8] |= 1 << UInt8((bit + index) % 8) }
        }
        set(6, 1, 1)
        for channel in 0..<4 { set(14 + channel * 14, 7, 127) }
        set(64, 1, 1)
        for place in 1..<16 { set(64 + place * 4, 4, place) }
        XCTAssertTrue(GLTFBC7.decode(bytes, at: 0, into: &pixels, start: 0, stride: 4))
        let weights = [0, 4, 9, 13, 17, 21, 26, 30, 34, 38, 43, 47, 51, 55, 60, 64]
        XCTAssertEqual(pixels, weights.map { UInt32(($0 * 255 + 32) >> 6) * 0x0101_0101 })
    }

    func testBlocksWithoutAModeAndOutsideTheDataAreRefused() {
        var pixels = [UInt32](repeating: 7, count: 16)
        let none = [UInt8](repeating: 0, count: 16), short = [UInt8](repeating: 1, count: 15)
        XCTAssertFalse(GLTFBC7.decode(none, at: 0, into: &pixels, start: 0, stride: 4))
        XCTAssertFalse(GLTFBC7.decode(short, at: 0, into: &pixels, start: 0, stride: 4))
        XCTAssertFalse(GLTFBC7.decode(none + none, at: 17, into: &pixels, start: 0, stride: 4))
        XCTAssertFalse(GLTFBC7.decode(none, at: -1, into: &pixels, start: 0, stride: 4))
        XCTAssertEqual(pixels, [UInt32](repeating: 7, count: 16))
    }
}
