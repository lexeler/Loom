import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class MissingImageTests: XCTestCase {
    private let named = LoomImageNames.named
    private let imageName = "missing\(UInt32.random(in: 0 ... .max))"
    private var lookups: [String] = []
    private var supplied: LoomImage?

    override func setUp() {
        super.setUp()
        LoomCaches.purge()
        LoomImageNames.named = { [weak self] name in
            self?.lookups.append(name)
            return self?.supplied
        }
    }

    override func tearDown() {
        LoomImageNames.named = named
        LoomCaches.purge()
        super.tearDown()
    }

    func testAMissingNameIsLookedUpOnceAndLooksTheSame() throws {
        let first = try pixels(), second = try pixels()
        XCTAssertEqual(lookups, [imageName])
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.contains { $0 != 0 })
    }

    func testAnotherSizeOfAMissingNameIsLookedUpAgain() throws {
        _ = try pixels(size: 24)
        _ = try pixels(size: 32)
        XCTAssertEqual(lookups, [imageName, imageName])
    }

    func testAnImageThatArrivesLaterReplacesTheMissingOne() throws {
        for names in [[imageName], [imageName, "other"]] as [Set<String>] {
            LoomCaches.purge()
            supplied = nil
            let missing = try pixels()
            supplied = square()
            LoomImageNames.invalidate(names)
            XCTAssertNotEqual(try pixels(), missing)
        }
    }

    func testMissingNamesAreCountedAndPurged() throws {
        XCTAssertEqual(LoomCaches.imageBytes, 0)
        _ = try pixels()
        XCTAssertTrue(LoomCaches.imageBytes > 0)
        LoomCaches.purge()
        XCTAssertEqual(LoomCaches.imageBytes, 0)
        _ = try pixels()
        XCTAssertEqual(lookups, [imageName, imageName])
    }

    private func square() -> LoomImage {
        LoomImage(NSImage(size: NSSize(width: 24, height: 24), flipped: false) { rect in
            NSColor.black.setFill()
            rect.fill()
            return true
        })
    }

    private func pixels(size: Int = 24) throws -> [UInt8] {
        let document = try LoomCompiler.compile("Image(\"\(imageName)\").frame(width: \(size), height: \(size))")
        let view = LoomView(document: document, theme: .light, frame: CGRect(x: 0, y: 0, width: size, height: size), trust: .app, rendersInitially: false)
        view.updateNow()
        var stack = [try XCTUnwrap(view.layer)]
        while let layer = stack.popLast() {
            if let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
                return [UInt8](try XCTUnwrap((contents as! CGImage).dataProvider?.data) as Data)
            }
            stack += layer.sublayers ?? []
        }
        return []
    }
}
