import XCTest
import LoomCore
@testable import LoomUI

final class TexturePixelsTests: XCTestCase {
    func testBufferSizeChecksPositiveBoundsAndOverflow() {
        XCTAssertEqual(LoomTexturePixels.bufferSize(height: 4, bytesPerRow: 256), 1024)
        XCTAssertNil(LoomTexturePixels.bufferSize(height: 0, bytesPerRow: 256))
        XCTAssertNil(LoomTexturePixels.bufferSize(height: 4, bytesPerRow: 0))
        XCTAssertNil(LoomTexturePixels.bufferSize(height: Int.max, bytesPerRow: 2))
    }

    func testFlipRowsVerticallySwapsRowsAndPreservesPadding() {
        var pixels: [UInt8] = [
            1, 2, 3, 4, 5, 6, 7, 8, 0xaa, 0xbb,
            11, 12, 13, 14, 15, 16, 17, 18, 0xcc, 0xdd,
            21, 22, 23, 24, 25, 26, 27, 28, 0xee, 0xff,
        ]
        LoomTexturePixels.flipRowsVertically(&pixels, width: 2, height: 3, bytesPerRow: 10)
        XCTAssertEqual(pixels, [
            21, 22, 23, 24, 25, 26, 27, 28, 0xaa, 0xbb,
            11, 12, 13, 14, 15, 16, 17, 18, 0xcc, 0xdd,
            1, 2, 3, 4, 5, 6, 7, 8, 0xee, 0xff,
        ])
    }

    func testFlipRowsVerticallyEvenHeightAndSingleRow() {
        var even: [UInt8] = [
            1, 0, 0, 255,
            2, 0, 0, 255,
            3, 0, 0, 255,
            4, 0, 0, 255,
        ]
        LoomTexturePixels.flipRowsVertically(&even, width: 1, height: 4, bytesPerRow: 4)
        XCTAssertEqual(even, [
            4, 0, 0, 255,
            3, 0, 0, 255,
            2, 0, 0, 255,
            1, 0, 0, 255,
        ])

        var single: [UInt8] = [9, 8, 7, 6]
        LoomTexturePixels.flipRowsVertically(&single, width: 1, height: 1, bytesPerRow: 4)
        XCTAssertEqual(single, [9, 8, 7, 6])
    }
}
