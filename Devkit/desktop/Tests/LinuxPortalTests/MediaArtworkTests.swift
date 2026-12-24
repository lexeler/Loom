import Foundation
import PlatformServices
import XCTest
@testable import LinuxPortal

final class MediaArtworkTests: XCTestCase {
    func testArtworkIsAPrivateLocalPNGAndKeepsItsURLForTheSameImage() throws {
        let artwork = MediaArtwork()
        let storage = TestStorage(Data(count: 4))
        let image = PlatformImage(width: 1, height: 1, storage: storage)
        let first = try XCTUnwrap(file(for: image, in: artwork))
        XCTAssertTrue(first.absoluteString.hasPrefix("file:///"))
        XCTAssertEqual(first.pathExtension, "png")
        XCTAssertEqual(try Data(contentsOf: first).prefix(8), Data([137, 80, 78, 71, 13, 10, 26, 10]))
        let directory = first.deletingLastPathComponent()
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o700)
        XCTAssertEqual(file(for: image, in: artwork), first)
        XCTAssertEqual(storage.reads, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [first.lastPathComponent])
    }

    func testReplacementAndRemovalPublishBeforeDeletingTheOldFile() throws {
        let artwork = MediaArtwork()
        let first = try XCTUnwrap(file(for: .empty, in: artwork))
        let replacement = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([255, 0, 0, 255]))))
        var uri = ""
        artwork.publish(replacement) {
            uri = $0
            XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        }
        let second = try XCTUnwrap(URL(string: uri))
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))

        artwork.publish(nil) {
            XCTAssertEqual($0, "")
            XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.deletingLastPathComponent().path))
    }

    func testClearAndDeinitRemoveOnlyTheirOwnDirectories() throws {
        var artwork: MediaArtwork? = MediaArtwork()
        let otherArtwork = MediaArtwork()
        let first = try XCTUnwrap(artwork.flatMap { file(for: .empty, in: $0) })
        let other = try XCTUnwrap(file(for: .empty, in: otherArtwork))
        XCTAssertNotEqual(first.deletingLastPathComponent(), other.deletingLastPathComponent())
        artwork?.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.deletingLastPathComponent().path))
        let reopened = try XCTUnwrap(artwork.flatMap { file(for: .empty, in: $0) })
        artwork = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.deletingLastPathComponent().path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }

    func testImpossibleDimensionsAreRejectedBeforeAccessingPixels() {
        let artwork = MediaArtwork()
        let storage = TestStorage(Data())
        for (width, height) in [(0, 1), (1, -1), (Int.max, Int.max), (4097, 1), (4096, 1025)] {
            artwork.publish(PlatformImage(width: width, height: height, storage: storage)) { XCTAssertEqual($0, "") }
        }
        XCTAssertEqual(storage.reads, 0)
    }

    func testMalformedStorageDoesNotReachTheResizer() throws {
        let artwork = MediaArtwork()
        let first = try XCTUnwrap(file(for: .empty, in: artwork))
        for bytes in [nil, Data(count: 4), Data(count: 513 * 4 + 1)] {
            let storage = TestStorage(bytes)
            artwork.publish(PlatformImage(width: 513, height: 1, storage: storage)) { XCTAssertEqual($0, "") }
            XCTAssertEqual(storage.reads, 1)
            XCTAssertEqual(storage.resizes, 0)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.deletingLastPathComponent().path))
    }

    func testSlicedPixelsEncodeDirectlyAndResizeWithBoundedDimensions() throws {
        let artwork = MediaArtwork()
        let bytes = Data([0, 255, 0, 0, 255, 0])[1..<5]
        let small = PlatformImage(width: 1, height: 1, storage: TestStorage(bytes))
        let smallFile = try XCTUnwrap(file(for: small, in: artwork))
        XCTAssertEqual(try Data(contentsOf: smallFile), PlatformPNG.encode(width: 1, height: 1, premultipliedRGBA: [255, 0, 0, 255]))

        let largeBytes = Data(count: 513 * 5 * 4 + 2)
        let large = PlatformImage(width: 513, height: 5, storage: TestStorage(largeBytes[1..<(largeBytes.count - 1)]))
        let largeFile = try XCTUnwrap(file(for: large, in: artwork))
        XCTAssertEqual(try Data(contentsOf: largeFile)[16..<24], Data([0, 0, 2, 0, 0, 0, 0, 5]))
    }

    func testAnUnavailableTemporaryDirectoryPublishesNoURL() throws {
        let artwork = MediaArtwork()
        let file = try XCTUnwrap(file(for: .empty, in: artwork))
        let blocked = MediaArtwork(temporaryDirectory: file)
        blocked.publish(.empty) { XCTAssertEqual($0, "") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    private func file(for image: PlatformImage, in artwork: MediaArtwork) -> URL? {
        var file: URL?
        artwork.publish(image) { file = $0.isEmpty ? nil : URL(string: $0) }
        return file
    }
}

private final class TestStorage: PlatformImageStorage {
    private let bytes: Data?
    private(set) var reads = 0
    private(set) var resizes = 0

    init(_ bytes: Data?) { self.bytes = bytes }

    func pixels() -> PlatformPixels? {
        reads += 1
        return bytes.map { PlatformPixels(premultipliedRGBA: $0) }
    }

    func pixels(width: Int, height: Int, colorSpace: PlatformColorSpace?) -> PlatformPixels? {
        resizes += 1
        return nil
    }
}
