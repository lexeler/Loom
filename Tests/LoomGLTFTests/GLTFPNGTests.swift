import Foundation
import LoomUI
import LoomWireBytes
import XCTest
@testable import LoomGLTF

extension GLTFPNG.Image {
    func fitted(_ limit: Int) -> Self {
        Self.render(width: width, height: height, maxDimension: limit) { y, buffer, start in
            let count = width * 4
            buffer.replaceSubrange(start..<(start + count), with: pixels[(y * count)..<((y + 1) * count)])
        }
    }

    func checkTextureSizes(_ bytes: [UInt8], named name: String) throws {
        for limit in [1, 3, 7, 32] {
            let expected = fitted(limit)
            let texture = try XCTUnwrap(GLTFTextureDecoder.rgba(Data(bytes), maxDimension: limit, maxSourcePixels: width * height), name)
            XCTAssertEqual([texture.width, texture.height], [expected.width, expected.height], "\(name) at \(limit)")
            XCTAssertEqual(Array(texture.pixels), expected.pixels, "\(name) at \(limit)")
        }
    }
}

final class GLTFPNGTests: XCTestCase {
    private struct Sample {
        let name: String
        let width: Int
        let height: Int
        let checksum: UInt32
        let png: String
    }

    private let samples = [
        Sample(name: "grayWithAlpha", width: 5, height: 5, checksum: 0x1A2A0F66, png: "iVBORw0KGgoAAAANSUhEUgAAAAUAAAAFCAQAAAAnZu5uAAAAI0lEQVR4XgE3AMj/BCgg+G2CDH6HAIQANLBZWSCNoa4gcgGNcuzn+Uwat8sAAAAfSURBVMYbf3z7AcsQRGx+ESDlrMwEV2JK9vz2/QDH4ns0Gb3aEJYUAAAAAElFTkSuQmCC"),
        Sample(name: "deepColor", width: 6, height: 5, checksum: 0xC5FC33C0, png: "iVBORw0KGgoAAAANSUhEUgAAAAYAAAAFEAIAAAC5qtbyAAAABnRSTlPCPpR5j1J86y+5AAAAN0lEQVR4XgG5AEb/AsI+lHmPUiSzS92nNbTIUu60yGWTtMgEFMI++xa0yLTIwj5QgQSDr5eHwS9QDjZBdEQsiwAAAI1JREFULvDXTO/H0rkvMpwATG2OQ+Bjt5dkAH8gACIDQBx/eShBkFhIpVvd08gLGjnfmPbeBAsaEuk3LNEVQJqv+WgwAx84BkXlqh3vq8HW8+wl7DU1Zhsqcr2JXY9VoEeEf+ccqXaDBgJyvd4BN09tK+w6V/IcB3K9nLnTnz3nh8ufc22E8opTcugeEARTx1V5K+JVRgAAAABJRU5ErkJggg=="),
        Sample(name: "blackAndWhite", width: 9, height: 7, checksum: 0x4CBB1D53, png: "iVBORw0KGgoAAAANSUhEUgAAAAkAAAAHAQAAAADy4FrNAAAAGUlEQVR4XmNcepvhawPTfgYW1TMMGQwMmg1Mlg0AQ9DdQAAAAARJREFUUOgGeflcB6MAAAAASUVORK5CYII="),
        Sample(name: "interlacedColor", width: 5, height: 5, checksum: 0x46DF3865, png: "iVBORw0KGgoAAAANSUhEUgAAAAUAAAAFCAYAAAH6aBZzAAAAd0lEQVR4XgFvAJD/AZxdPj4DGfdMTANMa0w+a/UmaATfXTQ+BF/v1w4BPkA1XR8d/67h7xgzA0ycPrLlDz5EAEw6E9tXTIELAr8i+GPnJstBA8ALmV3ODhHd5QIeBs4Galg3OfY8AUwLwQO/QZxaiuDh0fExAFbG782H4tOPOTIAAAADSURBVNgsHSBnLV0AAAAASUVORK5CYII="),
        Sample(name: "interlacedPalette", width: 5, height: 17, checksum: 0xED5CC4A8, png: "iVBORw0KGgoAAAANSUhEUgAAAAUAAAARBAMAAAGQAUvNAAAADFBMVEVu4XVpmNRvXufFNkubJ+20AAAAAnRSTlOTDCVJWMoAAAAYSURBVHheDcuxDYAwDATA99sFZYAFIhbAivcfAZqLzeQAAAA+SURBVCkdXVYgiIIycP0pxHWyxK7OYFOYWxUX2DxEdkjiliVQ2OyxDEXAWRGLWwOkjKGvnliTs9//xsF6pQ+gnRNiSltwkgAAAABJRU5ErkJggg=="),
    ]

    private func bytes(_ sample: Sample) throws -> [UInt8] { [UInt8](try XCTUnwrap(Data(base64Encoded: sample.png))) }

    func testReadsEveryColorKindDepthAndInterlacing() throws {
        for sample in samples {
            let image = try XCTUnwrap(GLTFPNG.rgba(bytes(sample), maxSourcePixels: 1024), sample.name)
            try image.checkTextureSizes(bytes(sample), named: sample.name)
            XCTAssertEqual([image.width, image.height], [sample.width, sample.height], sample.name)
            XCTAssertEqual(LoomInflater.crc32(image.pixels[...]), sample.checksum, sample.name)
        }
    }

    func testEveryRowFilterRestoresTheSamePixels() throws {
        var seed: UInt64 = 7
        func random() -> UInt8 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return UInt8(truncatingIfNeeded: seed >> 56)
        }
        for (kind, channels) in [(UInt8(0), 1), (4, 2), (2, 3), (6, 4)] {
            for depth in kind == 0 ? [1, 8, 16] : [8, 16] {
                for width in [1, 2, 9, 33] {
                    let count = (width * channels * depth + 7) / 8
                    let distance = max(1, channels * depth / 8)
                    let rows = (0..<40).map { row in (0..<count).map { _ in row % 3 == 0 ? random() : random() & 7 } }
                    let expected = try XCTUnwrap(GLTFPNG.rgba(png(width, depth, kind, rows, distance) { _ in 0 }, maxSourcePixels: 4096))
                    for filter in 0...4 {
                        XCTAssertEqual(GLTFPNG.rgba(png(width, depth, kind, rows, distance) { _ in filter }, maxSourcePixels: 4096)?.pixels, expected.pixels, "\(kind) \(depth) \(width) \(filter)")
                    }
                    let mixed = png(width, depth, kind, rows, distance) { ($0 * 7 + $0 / 5) % 5 }
                    XCTAssertEqual(GLTFPNG.rgba(mixed, maxSourcePixels: 4096)?.pixels, expected.pixels, "\(kind) \(depth) \(width)")
                    XCTAssertNil(GLTFPNG.rgba(png(width, depth, kind, rows, distance) { $0 == 39 ? 5 : 0 }, maxSourcePixels: 4096))
                }
            }
        }
    }

    private func png(_ width: Int, _ depth: Int, _ kind: UInt8, _ rows: [[UInt8]], _ distance: Int, filter: (Int) -> Int) -> [UInt8] {
        var raw: [UInt8] = []
        for (y, row) in rows.enumerated() {
            raw.append(UInt8(filter(y)))
            for (x, value) in row.enumerated() {
                let left = x < distance ? 0 : Int(row[x - distance])
                let above = y == 0 ? 0 : Int(rows[y - 1][x])
                let corner = x < distance || y == 0 ? 0 : Int(rows[y - 1][x - distance])
                let aim = left + above - corner
                let nearest = [left, above, corner].min { abs(aim - $0) < abs(aim - $1) } ?? 0
                let guesses: [Int] = [0, left, above, (left + above) / 2, nearest, 0]
                raw.append(value &- UInt8(guesses[filter(y)]))
            }
        }
        func number(_ value: Int, _ count: Int) -> [UInt8] { (0..<count).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        func chunk(_ name: String, _ body: [UInt8]) -> [UInt8] {
            let tagged = Array(name.utf8) + body
            return number(body.count, 4) + tagged + number(Int(LoomInflater.crc32(tagged[...])), 4)
        }
        var stored: [UInt8] = [0x78, 0x01, 1]
        for size in [raw.count, ~raw.count] { stored += [UInt8(truncatingIfNeeded: size), UInt8(truncatingIfNeeded: size >> 8)] }
        stored += raw + number(Int(checksum(raw)), 4)
        let header = number(width, 4) + number(rows.count, 4) + [UInt8(depth), kind, 0, 0, 0]
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        for (name, body) in [("IHDR", header), ("IDAT", stored), ("IEND", [])] { bytes += chunk(name, body) }
        return bytes
    }

    private func checksum(_ bytes: [UInt8]) -> UInt32 {
        let sums = bytes.reduce((low: 1, high: 0)) { sums, byte in
            let low = (sums.low + Int(byte)) % 65521
            return (low, (sums.high + low) % 65521)
        }
        return UInt32(sums.high << 16 | sums.low)
    }

    func testAdlerChecksumOfLongInput() {
        for count in [0, 1, 5551, 5552, 5553, 11104, 11105, 200_000] {
            let full = [UInt8](repeating: 255, count: count)
            XCTAssertEqual(LoomInflater.adler32(full), checksum(full), "\(count)")
            let mixed = (0..<count).map { UInt8(truncatingIfNeeded: ($0 &* 2_654_435_761) >> 13) }
            XCTAssertEqual(LoomInflater.adler32(mixed), checksum(mixed), "\(count)")
        }
    }

    func testBadPaletteIndexDoesNotInheritThePreviousRowsColor() throws {
        let bytes = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAACCAMAAACuX0YVAAAAA1BMVEX/AAAZ4gk3AAAADElEQVR4nGNgYGAEAAAFAAL1TUHOAAAAAElFTkSuQmCC"))
        let fitted = try XCTUnwrap(GLTFTextureDecoder.rgba(bytes, maxDimension: 1, maxSourcePixels: 2))
        XCTAssertEqual(Array(fitted.pixels), [128, 0, 0, 255])
    }

    func testResamplingOnlyNeedsOneVisitPerRow() {
        var seen = [Int]()
        let fitted = GLTFPNG.Image.render(width: 19, height: 23, maxDimension: 7) { y, output, start in
            XCTAssertEqual(start, 0)
            XCTAssertEqual(output.count, 19 * 4)
            seen.append(y)
        }
        XCTAssertEqual(seen, Array(0..<23))
        XCTAssertEqual([fitted.width, fitted.height], [6, 7])
    }

    func testStoresPremultipliedColor() throws {
        let png = try XCTUnwrap(LoomPortablePNG.encodeRGBA(width: 2, height: 1, pixels: [255, 128, 0, 128, 10, 20, 30, 0]))
        XCTAssertEqual(GLTFPNG.rgba(png, maxSourcePixels: 2)?.pixels, [128, 64, 0, 128, 0, 0, 0, 0])
    }

    func testRejectsImagesOverThePixelLimitAndCutFiles() throws {
        for sample in samples {
            let png = try bytes(sample)
            XCTAssertNil(GLTFPNG.rgba(png, maxSourcePixels: sample.width * sample.height - 1), sample.name)
            XCTAssertNil(GLTFPNG.rgba(png, maxSourcePixels: sample.width * sample.height - 1, maxDimension: 1), sample.name)
            for length in 0..<png.count { XCTAssertNil(GLTFPNG.rgba(Array(png.prefix(length)), maxSourcePixels: 1024), sample.name) }
        }
    }

    func testRejectsDamagedImportantChunks() throws {
        for sample in samples {
            let png = try bytes(sample)
            for index in 16..<33 {
                var damaged = png
                damaged[index] ^= 1
                XCTAssertNil(GLTFPNG.rgba(damaged, maxSourcePixels: 1024), "\(sample.name) byte \(index)")
            }
        }
    }

    func testLargeImagesShrinkToTheAverageOfTheirPixels() throws {
        let pixels = (0..<16).flatMap { index -> [UInt8] in [index % 4 < 2 ? 200 : 40, index < 8 ? 100 : 0, UInt8(index % 2) * 100, 255] }
        let image = GLTFPNG.Image(width: 4, height: 4, pixels: pixels)
        XCTAssertEqual(image.fitted(2).pixels, [200, 100, 50, 255, 40, 100, 50, 255, 200, 0, 50, 255, 40, 0, 50, 255])
        XCTAssertEqual(image.fitted(4).pixels, pixels)
        let wide = GLTFPNG.Image(width: 9, height: 2, pixels: [UInt8](repeating: 77, count: 72)).fitted(4)
        XCTAssertEqual([wide.width, wide.height], [4, 1])
        XCTAssertEqual(wide.pixels, [UInt8](repeating: 77, count: 16))
    }
}
