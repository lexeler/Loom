import Foundation
import LoomWireBytes
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomDesktop

final class LargeFillProbeTests: XCTestCase {
    func testAStillFillLargerThan128PixelsIsOnTheScreen() throws {
        let block = "shader plain \"\"\"\nLOOM_FILL(plain) { return half4(0.0h, 1.0h, 0.0h, 1.0h); }\n\"\"\"\n"
        for side in [60, 200] {
            let bytes = try picture(block + "MetalView(\"plain\").frame(width: \(side), height: \(side))", CGSize(width: side, height: side))
            XCTAssertEqual(Array(bytes[(side * side * 2 + side) * 4..<(side * side * 2 + side) * 4 + 4]), [0, 255, 0, 255], "\(side) pt")
        }
    }
    private func picture(_ source: String, _ size: CGSize) throws -> [UInt8] {
        let screen = try Screen(document: LoomCompiler.compile(source, trust: .untrusted), title: "", size: size, state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["shader.loom", "--shot", file.path, "--scale", "2"])))
        return try unpacked(Data(contentsOf: file), Int(size.width) * 2, Int(size.height) * 2)
    }
    private func unpacked(_ file: Data, _ width: Int, _ height: Int) throws -> [UInt8] {
        let file = [UInt8](file)
        func number(_ at: Int) -> Int { file[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
        XCTAssertEqual([number(16), number(20), Int(file[24]), Int(file[25])], [width, height, 8, 6])
        var at = 8, packed: [UInt8] = []
        while at + 12 <= file.count {
            let count = number(at)
            if file[at + 4..<at + 8].elementsEqual("IDAT".utf8) { packed += file[at + 8..<at + 8 + count] }
            at += count + 12
        }
        let row = width * 4, lines = try XCTUnwrap(LoomInflater.zlib(packed, expected: (row + 1) * height))
        var out = [UInt8](repeating: 0, count: row * height)
        for y in 0..<height {
            for x in 0..<row {
                let left = x < 4 ? 0 : Int(out[y * row + x - 4]), up = y == 0 ? 0 : Int(out[(y - 1) * row + x]), corner = x < 4 || y == 0 ? 0 : Int(out[(y - 1) * row + x - 4])
                let guess = left + up - corner, far = [left, up, corner].map { abs(guess - $0) }
                let paeth = far[0] <= far[1] && far[0] <= far[2] ? left : far[1] <= far[2] ? up : corner
                let base = [0, left, up, (left + up) / 2, paeth][Int(lines[y * (row + 1)])]
                out[y * row + x] = lines[y * (row + 1) + 1 + x] &+ UInt8(base)
            }
        }
        return out
    }
}
