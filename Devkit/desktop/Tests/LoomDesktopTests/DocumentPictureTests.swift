#if os(Linux) || os(Windows)
@testable import LoomDesktop
import LoomCompiler
import LoomCore
import LoomUI
import XCTest

final class DocumentPictureTests: XCTestCase {
    override func setUp() { DesktopStage.install() }

    private func ink(_ body: String, _ size: CGSize = CGSize(width: 40, height: 20), images: [String: LoomPixelImage] = [:]) throws -> LoomContextInk {
        let ink = LoomContextInk(document: try LoomCompiler.compile(body))
        ink.prepare(state: [:], size: size, theme: .light, images: images)
        return ink
    }

    private func pixel(_ image: LoomPixelImage, _ x: Int, _ y: Int) -> [UInt8] { Array(image.pixels[y * image.bytesPerRow + x * 4 ..< y * image.bytesPerRow + x * 4 + 4]) }

    func testPicturesMeasureTheirOwnTextOnAnyThread() throws {
        let lock = NSLock()
        var all: [[CGSize]] = []
        DispatchQueue.concurrentPerform(iterations: 24) { _ in
            let ink = try? ink("""
            import text
            ZStack {
                let font = ["size": 20, "weight": "bold", "design": "rounded"]
                let size = text.measure("AC", font, nil, 1)
                let edges = text.ink("AC", font)
                Rect().frame(width: size[0] ?? 0, height: size[1] ?? 0).id("box")
                Rect().frame(width: edges[2] ?? 0, height: edges[3] ?? 0).id("ink")
            }
            """, CGSize(width: 100, height: 100))
            let measured = ["box", "ink"].map { ink?.geometry(of: $0)?.frame.size ?? .zero }
            lock.lock()
            all.append(measured)
            lock.unlock()
        }
        let first = try XCTUnwrap(all.first)
        XCTAssertGreaterThan(first[0].width, 20)
        XCTAssertGreaterThan(first[1].width, 15)
        XCTAssertLessThan(first[1].height, first[0].height)
        XCTAssertEqual(all, Array(repeating: first, count: 24))
    }

    func testADocumentBecomesAPicture() throws {
        let stamp = try XCTUnwrap(LoomPixelImage(width: 2, height: 2, bytesPerRow: 8, pixels: (0 ..< 4).flatMap { _ in [255, 0, 0, 255] as [UInt8] }))
        let source = "ZStack(alignment: .topLeading) { Rect().fill(\"#ff0000\").frame(width: 20, height: 20); Path(\"M0 0h1v1h-1zM20 0h20v10h-20zM39 19h1v1h-1z\").fill(\"#00ff00\").frame(width: 40, height: 20); Image(\"stamp\").frame(width: 10, height: 10).offset(x: 30, y: 10) }.frame(width: 40, height: 20)"
        let image = try XCTUnwrap(ink(source, images: ["stamp": stamp]).renderedImage(scale: 2))
        XCTAssertEqual([image.width, image.height], [80, 40])
        XCTAssertEqual(pixel(image, 20, 20), [0, 0, 255, 255])
        XCTAssertEqual(pixel(image, 60, 10), [0, 255, 0, 255])
        XCTAssertEqual(pixel(image, 70, 30), [255, 0, 0, 255])
        XCTAssertEqual(pixel(image, 50, 30), [0, 0, 0, 0])
    }

    func testAPictureIsTheSameFromAnotherThreadAndDrawnOverAnEarlierOne() throws {
        let words = "Text(\"Ag\").fontSize(12).color(\"#0000ff\").frame(width: 40, height: 20)"
        let first = try XCTUnwrap(ink(words).renderedImage(scale: 2))
        XCTAssertTrue(first.pixels.contains(255))
        let done = expectation(description: "drawn"), body = words
        var other: LoomPixelImage?
        Thread.detachNewThread {
            other = (try? self.ink(body))?.renderedImage(scale: 2)
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        XCTAssertEqual(other?.pixels.filter { $0 > 0 }.count, first.pixels.filter { $0 > 0 }.count)
        XCTAssertTrue(other?.pixels == first.pixels)
        let paper = try XCTUnwrap(ink("Rect().fill(\"#ffffff\").frame(width: 40, height: 20)").renderedImage(scale: 2))
        let both = try XCTUnwrap(ink(words).renderedImage(scale: 2, over: paper))
        XCTAssertEqual(pixel(both, 0, 0), [255, 255, 255, 255])
        XCTAssertNotEqual(both.pixels, paper.pixels)
        XCTAssertNil(try ink(words).renderedImage(scale: 1, over: paper))
    }
}
#endif
