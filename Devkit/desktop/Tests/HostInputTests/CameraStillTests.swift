#if os(Linux) || os(Windows)
import Foundation
@testable import HostInput
import PlatformServices
import XCTest

final class CameraStillTests: XCTestCase {
    func testAPhotoIsAnUprightJPEG() throws {
        let look = PlatformVideoFrame.Look(matrix: .bt601, isFullRange: true, turn: .quarter)
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 64, height: 32, look: look, planes: [UInt8](repeating: 120, count: 2048) + [UInt8](repeating: 160, count: 1024)))
        let still = try XCTUnwrap(CameraStill(frame))
        XCTAssertEqual([still.width, still.height], [32, 64])
        XCTAssertEqual(still.rgba.count, 32 * 64 * 4)
        XCTAssertEqual(Array(still.rgba.prefix(4)), [165, 86, 177, 255])
        let photo = try XCTUnwrap(still.jpeg(Platform.headless()))
        XCTAssertEqual(photo.prefix(3), Data([0xFF, 0xD8, 0xFF]))
        XCTAssertNil(CameraStill(try XCTUnwrap(PlatformVideoFrame(width: 5, height: 4, planes: [UInt8](repeating: 0, count: 32)))))
    }
}
#endif
