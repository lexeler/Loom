#if (os(Linux) || os(Windows)) && LOOM_PLATFORM_SERVICES
import Foundation
import LoomUI
import PlatformServices
import XCTest
@testable import LoomDesktop
@testable import LoomRenderer

final class CameraLayerTests: XCTestCase {
    private func frame(_ luma: UInt8, blue: UInt8 = 128, red: UInt8 = 128, turn: PlatformVideoFrame.Turn = .none) throws -> PlatformVideoFrame {
        let planes = [UInt8](repeating: luma, count: 32) + [UInt8](repeating: blue, count: 8) + [UInt8](repeating: red, count: 8)
        return try XCTUnwrap(PlatformVideoFrame(width: 8, height: 4, look: .init(isFullRange: true, turn: turn), planes: planes))
    }

    private func settle() {
        let settled = expectation(description: "main queue")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 10)
    }

    func testAFrameKeepsItsRedAndBlue() throws {
        let layer = CameraLayer()
        for (luma, blue, red, wanted) in [(74, 110, 208, [41, 40, 200, 255]), (75, 195, 112, [199, 70, 50, 255])] as [(UInt8, UInt8, UInt8, [Int])] {
            layer.show(try frame(luma, blue: blue, red: red))
            settle()
            let shown = try XCTUnwrap(layer.picture).pixels.prefix(4).map(Int.init)
            for (value, level) in zip(shown, wanted) { XCTAssertEqual(value, level, accuracy: 2, "\(shown)") }
        }
    }

    func testTheNewestFrameFillsTheLayer() throws {
        let layer = CameraLayer()
        layer.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        layer.show(try frame(10))
        layer.show(try frame(200, turn: .quarter))
        XCTAssertNil(layer.picture)
        settle()
        let picture = try XCTUnwrap(layer.picture)
        XCTAssertEqual([picture.width, picture.height], [4, 8])
        XCTAssertEqual(Array(picture.pixels.prefix(4)), [200, 200, 200, 255])
        let shown = try XCTUnwrap(layer.pictureFrame)
        XCTAssertEqual(shown.width, 40, accuracy: 0.01)
        XCTAssertEqual(shown.height, 80, accuracy: 0.01)
        layer.clear()
        settle()
        XCTAssertNil(layer.picture)
        layer.show(try frame(10))
        layer.clear()
        settle()
        XCTAssertNil(layer.picture)
    }
}
#endif
