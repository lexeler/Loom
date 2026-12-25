import CLoomHost
import Foundation
import LoomCompiler
@testable import LoomDesktop
import XCTest

final class CanvasEdgeTests: XCTestCase {
    func testAnEdgeIsRoundedToThePixelThatGPUIDraws() throws {
        defer { Desktop.draw = nil }
        let steps = (-12...12).filter { abs($0) != 8 }, size = CGSize(width: 40, height: 60)
        for scale in [1, 1.5, 2] {
            let areas = steps.enumerated().map { row, step in
                Area(left: (8.5 + Double(step) / 2048) / scale, top: Double(row * 2), right: (20.5 + Double(step) / 2048) / scale, bottom: Double(row * 2 + 2))
            }
            Desktop.draw = { _ in
                loom_quad(0, 0, 40, 60, 0, 0, 0, 0, 0x000000ff, 0, 0)
                for area in areas { loom_quad(Float(area.left), Float(area.top), Float(area.right - area.left), 2, 0, 0, 0, 0, 0xffffffff, 0, 0) }
            }
            let screen = try Screen(document: LoomCompiler.compile("Rect()"), title: "", size: size, state: [:])
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            XCTAssertTrue(try Desktop.run(screen, Options(["edges.loom", "--shot", file.path, "--scale", "\(scale)"])))
            let width = Int(40 * scale), bytes = try DocumentShaderTests.unpacked(Data(contentsOf: file), width, Int(60 * scale))
            var canvas = Canvas()
            canvas.scale = scale
            for (area, step) in zip(areas, steps) {
                let row = Int((area.top + 1) * scale), white = (0..<width).filter { bytes[(row * width + $0) * 4] == 255 }, edges = canvas.edges(area)
                XCTAssertEqual([white.first, white.last.map { $0 + 1 }], [Int(edges.left), Int(edges.right)], "\(step) of 2048 beside the middle, scale \(scale)")
            }
        }
    }
}
