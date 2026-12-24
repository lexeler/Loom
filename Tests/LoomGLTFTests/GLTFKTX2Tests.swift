import Foundation
import Loom3D
import LoomModelPayload
import LoomWireBytes
import XCTest
@testable import LoomGLTF

final class GLTFKTX2Tests: XCTestCase {
    private struct Sample {
        let name: String
        let width: Int
        let height: Int
        let checksums: [UInt32]
        let ktx: String

        func size(_ level: Int) -> (width: Int, height: Int) { (max(1, width >> level), max(1, height >> level)) }
    }

    private let samples = [
        Sample(name: "everyMode", width: 76, height: 8, checksums: [0xDB2409EC], ktx: "q0tUWCAyMLsNChoKAAAAAAEAAABMAAAACAAAAAAAAAAAAAAAAQAAAAEAAAAAAAAAaAAAACwAAACUAAAAMAAAAAAAAAAAAAAAAAAAAAAAAADQAAAAAAAAAGACAAAAAAAAYAIAAAAAAAAsAAAAAAAAAAIAKACmAQIAAwMAABAAAAAAAAAAAAB/AwAAAAAAAAAA/////ywAAABLVFh3cml0ZXIAa3R4IGNyZWF0ZSB2NC40LjIgLyBsaWJrdHggdjQuNC4yAAAAAAAAAAAAAAAAAGElz3NMSaHdJz5Nj6tfW9u1EJnsBej9x8HXNHd2SKtzveJRglBF5Noy2l6WeWudMCNpnM3CcQyDhp7LeXn+P6FTiJDKJRSpL5N5GBjG7VNyi69MJCUvNhdf0eeJP91Ez9v57+MnL4WxYn9romeruArHhu6YNAdx+3K9amW4Xfr2l3dnp1OXKb1+hJWdOA1rpm+IUQinWIWfhBbXA9Bl6tSKkysQ070+D2WKIAkLfbEwjCsr4Tj67z0lkoCZFH6zB8YcMseuaMR2E/aHU7ilxnA/HkmX7U2p1+qUADJgUeWETTPQO00o6qN0hE1LKSLxf4UOLQHvSpap39LBFTeSE3WVFKEnHq81R7KmImiJZWb/paXl/j/sgu7aXRjXqtJMFfkCM7WnzAVB/AG2UMKiC8JhYss6emhMg7CF/kla0p0H9Sr6EU8XKpBwcSvELhmhGx2awGbk+5gbXLS52LOceEqjiqsRHURC9QXvUgQVS+nYk7bTAd8LqDZUCrA1QaJS7WsDZQ0IFlF4RVseYKnN+Pobanq1y5q9ZQ9zd2sUpLISBziFkAH1I6HdP9Ayz3xMx/ebPlYTFU8WPm+rT/FUJFWP1uDT+bLN9tgY+Whk8Q7C8rM0HhjqdCLeRxM/rgD/tMAr3hmv8s0ClCxVDyxMBncemgnMhnOgfEhQfC2LoJyuf/ctj7IHOjDPb4pyZAFFgo2x0DD6Zjv8SGtdu95k/8QFD4chjbBSa7KDyqS3jj1ilXfT3UAcFWXeo7ZraRB0/aXcHgCJSBFFNv1E3WTOjvh5O5D5RmCszYLZvZfIdNxN"),
        Sample(name: "packed", width: 21, height: 13, checksums: [0xDB36D779, 0x371457C8, 0xC2DC9072, 0x957750CA, 0x39052AAB], ktx: "q0tUWCAyMLsNChoKAAAAAAEAAAAVAAAADQAAAAAAAAAAAAAAAQAAAAUAAAACAAAAyAAAACwAAAD0AAAAUAAAAAAAAAAAAAAAAAAAAAAAAAAIAgAAAAAAAPMAAAAAAAAAgAEAAAAAAACfAQAAAAAAAGkAAAAAAAAAYAAAAAAAAAB2AQAAAAAAACkAAAAAAAAAIAAAAAAAAABdAQAAAAAAABkAAAAAAAAAEAAAAAAAAABEAQAAAAAAABkAAAAAAAAAEAAAAAAAAAAsAAAAAAAAAAIAKACmAQIAAwMAABAAAAAAAAAAAAB/AwAAAAAAAAAA/////ywAAABLVFh3cml0ZXIAa3R4IGNyZWF0ZSB2NC40LjIgLyBsaWJrdHggdjQuNC4yABwAAABLVFh3cml0ZXJTY1BhcmFtcwAtLXpzdGQgMTgAKLUv/SAQgQAAV5dFdrGeQgIAAAAAAAAAACi1L/0gEIEAACYAUTXH0bLOs8/7n//5n/8otS/9ICABAQAUODnBVpP9tbO6157pKukqJtARLqIa0vppjwFg29u2bSi1L/0gYAEDAAzQHlgGCUpAoA7sQx7pk3wMAHwBUKAESdwHXcMmreI4DNB+oVGghAR0d/X/HhECACASpA4FGBRYbERDPEM8QzwPIn2bOYbUW+8HGuIFeXl5JDOeY2wYJATAzHx3fHd8dyi1L/1ggABNBwBSiywtgG0OADzBs6rDh25qhxqi4H9LCdz2kSOLr5qCz4AmUyxEb2IQ+JO9NyTyt5QpfzD1yHBZYPlCfInHceQa+hrvvTNcJv5aegDUsBRy+jYh2Ut9vzXR1ZnyrKT/P+6dNKCIbuIw0PIfpc5lkZrOVMi133QuhWqaomxxujpDDBvpVqFIfBY7it0+FUxAsBkQDHkFYD7vM+qS5Kjp6wtu7LPosXjrONeis8+7MtfqtvXDqTgdGSigGCXTAWAkEKkWeOTBOEMUgPeOpvgolgLtzk+08cQBGXkIaJxwuJGa0Bpx7J6N3ujoCQ=="),
        Sample(name: "opaque", width: 38, height: 27, checksums: [0x0BE3A2A4, 0xF4AF19F2, 0xEE11D55D, 0x74863C9F, 0x4710E1DD, 0x6A49E34E], ktx: "q0tUWCAyMLsNChoKAAAAAAEAAAAmAAAAGwAAAAAAAAAAAAAAAQAAAAYAAAABAAAA4AAAACwAAAAMAQAAVAAAAGABAAAAAAAA2AEAAAAAAABZAwAAAAAAACIAAAAAAAAAAAAAAAAAAABEAwAAAAAAABUAAAAAAAAAAAAAAAAAAAA+AwAAAAAAAAYAAAAAAAAAAAAAAAAAAAA8AwAAAAAAAAIAAAAAAAAAAAAAAAAAAAA6AwAAAAAAAAIAAAAAAAAAAAAAAAAAAAA4AwAAAAAAAAIAAAAAAAAAAAAAAAAAAAAsAAAAAAAAAAIAKACjAQIAAwMAAAgAAAAAAAAAAAA/AAAAAAAAAAAA/////ywAAABLVFh3cml0ZXIAa3R4IGNyZWF0ZSB2NC40LjIgLyBsaWJrdHggdjQuNC4yAB8AAABLVFh3cml0ZXJTY1BhcmFtcwAtLXFsZXZlbCAxMjgAAC4AHACWAAAAcQAAAEUAAAAAAAAAAAAAAAAAAAAiAAAAAAAAAAAAAAAAAAAAAAAAABUAAAAAAAAAAAAAAAAAAAAAAAAABgAAAAAAAAAAAAAAAAAAAAAAAAACAAAAAAAAAAAAAAAAAAAAAAAAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAAAAAAAIEADhgEAAmmZE5tFW7QmEOABwAAIgjCUh9Zsrs3ERQII0IBhAIBAlGFehlVmQAAiAAAAAASC2kgSuBGhfXmMlOxkQ81O6/JZ3/7N5S+LTbyQZF//6lWPmwZ2T8oIDJOEW81RUD4B3OFUx9uNdkrNyxdNZA0hgmsMUUYedggMIH8BZDfNMhRWZc/Z/nHcEekEByjUD58CNPD39wf4//+H+v///////////6/69/8H8Ff/B9i/3wcgq/0lMzU1NVU1Nd0XtBRcV1VVVc1NxU9NS0tLq0qj+K9SBfivUgX6r1Kt+qfKBPqvqqr6r6qqqrq6urqqqlKtsrS0tNTW1tZ+1ayqMlM1+wcBwUQAAAAAQBgGkT9lALsLMDUAAABBIADyBI1mBjAQrgt4YysAwkAQ/AVEjc+ZJUXKCB7AaCV4iC0AJgAIAAAAQCBqIACqAWoGsgNuoWURgRdmzJToNaGrn0nUUrnB53DpGb9NpwQbc7c0QfDH2QQvdFYXPgIhfgBORxBWAAI1hKgQ1E5YQMUC"),
        Sample(name: "alpha", width: 29, height: 18, checksums: [0x1A704378], ktx: "q0tUWCAyMLsNChoKAAAAAAEAAAAdAAAAEgAAAAAAAAAAAAAAAQAAAAEAAAABAAAAaAAAADwAAACkAAAAVAAAAPgAAAAAAAAA9gAAAAAAAADuAQAAAAAAAD4AAAAAAAAAAAAAAAAAAAA8AAAAAAAAAAIAOACjAQIAAwMAAAgIAAAAAAAAAAA/AAAAAAAAAAAA/////0AAPw8AAAAAAAAAAP////8sAAAAS1RYd3JpdGVyAGt0eCBjcmVhdGUgdjQuNC4yIC8gbGlia3R4IHY0LjQuMgAfAAAAS1RYd3JpdGVyU2NQYXJhbXMALS1xbGV2ZWwgMjAwAAAIABoAPAAAAFAAAABCAAAAAAAAAAAAAAAAAAAAIQAAACEAAAAdAAAAH8ATgAEAgCGXnowoGA/gDUAAAMAgduyLiCKiAKYEAAAAAACQZAEEIAoAAAAAIEQNZC7eKI7g8XR8trIMAAgiBQjAMAxFH+T6oTZ2jIDZGPNQFaVqSlQEYmgCOvowAAyvwsHvcgRqLgysZOQGOAAHIp4AxhgDiDnnFcD/rkU2S0cuyUXlt9PIZolH7x0AQZwAAgCEgVgscEhFANKwgAMshKlT7xGACAADAAjCoLgNtoDHgQQgCAPHj6yOB4/BCgIhfWAAzAAAAAAAACAGEAD7d7bBwk+GDsx379PYjVxolqHXegg8BP+CetkQGtOEuwCzdCMHR8xcWwfxyvsQIIoSXMGoGpLpF5Fn4pK5lg=="),
        Sample(name: "gray", width: 24, height: 16, checksums: [0x8115E0FF], ktx: "q0tUWCAyMLsNChoKAAAAAAEAAAAYAAAAEAAAAAAAAAAAAAAAAQAAAAEAAAABAAAAaAAAACwAAACUAAAAVAAAAOgAAAAAAAAAhgAAAAAAAABuAQAAAAAAAAIAAAAAAAAAAAAAAAAAAAAsAAAAAAAAAAIAKACjAQEAAwMAAAgAAAAAAAAAAAA/AwAAAAAAAAAA/////ywAAABLVFh3cml0ZXIAa3R4IGNyZWF0ZSB2NC40LjIgLyBsaWJrdHggdjQuNC4yAB4AAABLVFh3cml0ZXJTY1BhcmFtcwAtLXFsZXZlbCA2MAAAAAYAAQAsAAAABQAAAC0AAAAAAAAAAAAAAAAAAAACAAAAAAAAAAAAAAAHwAwAAAAAAABSTABTAgAAAABAUNIBGAAzAAAAAAAASBEAJgAAAAAAABCGMiQnJycHYMCUAAAAAAAAslImAEwAAAAAAAAgCAETAQAAAAAASBsLYCIAAAAAAACpAAQA8Qc=")
    ]

    private func bytes(_ sample: Sample) throws -> [UInt8] { [UInt8](try XCTUnwrap(Data(base64Encoded: sample.ktx))) }

    private func sample(_ name: String) throws -> Sample { try XCTUnwrap(samples.first { $0.name == name }) }

    private func opened(_ name: String) throws -> [UInt8] { try bytes(sample(name)) }

    private func onASmallStack(_ body: @escaping () -> Void) {
        let done = expectation(description: "thread"), thread = Thread {
            body()
            done.fulfill()
        }
        thread.stackSize = 512 << 10
        thread.start()
        wait(for: [done], timeout: 120)
    }

    func testReadsTheSamePixelsAsTheKhronosTools() throws {
        for sample in samples where sample.name != "gray" {
            for (level, checksum) in sample.checksums.enumerated() {
                let size = sample.size(level)
                let image = try XCTUnwrap(GLTFKTX2.rgba(bytes(sample), maxSourcePixels: size.width * size.height, maxDimension: max(size.width, size.height)), "\(sample.name) \(level)")
                XCTAssertEqual([image.width, image.height], [size.width, size.height], "\(sample.name) \(level)")
                XCTAssertEqual(LoomInflater.crc32(image.pixels[...]), checksum, "\(sample.name) \(level)")
            }
        }
    }

    func testOneChannelIsGray() throws {
        let sample = try sample("gray"), image = try XCTUnwrap(GLTFKTX2.rgba(bytes(sample), maxSourcePixels: 384))
        let red = stride(from: 0, to: image.pixels.count, by: 4).flatMap { [image.pixels[$0], 0, 0, 255] as [UInt8] }
        XCTAssertEqual(LoomInflater.crc32(red[...]), sample.checksums[0])
        for index in stride(from: 0, to: image.pixels.count, by: 4) { XCTAssertEqual(Set(image.pixels[index..<(index + 3)]).count, 1) }
    }

    func testAStoredLevelIsUsedOnlyWhenItIsLargeEnough() throws {
        let opaque = try opened("opaque")
        for (limit, size) in [(38, [38, 27]), (37, [37, 26]), (20, [20, 14]), (19, [19, 13]), (9, [9, 6]), (5, [5, 3]), (1, [1, 1])] {
            let image = try XCTUnwrap(GLTFKTX2.rgba(opaque, maxSourcePixels: 1026, maxDimension: limit), "\(limit)")
            XCTAssertEqual([image.width, image.height], size, "\(limit)")
        }
        XCTAssertNil(GLTFKTX2.rgba(opaque, maxSourcePixels: 1025, maxDimension: 20))
        XCTAssertNotNil(GLTFKTX2.rgba(opaque, maxSourcePixels: 247, maxDimension: 19))
    }

    func testAlphaIsKeptOnlyWhenItIsAsked() throws {
        for name in ["alpha", "packed", "everyMode"] {
            let ktx = try opened(name), size = try sample(name).size(0), pixels = size.width * size.height
            let clear = try XCTUnwrap(GLTFKTX2.rgba(ktx, maxSourcePixels: pixels)), solid = try XCTUnwrap(GLTFKTX2.rgba(ktx, maxSourcePixels: pixels, keepsAlpha: false))
            XCTAssertTrue(stride(from: 3, to: clear.pixels.count, by: 4).contains { clear.pixels[$0] < 255 }, name)
            for index in stride(from: 0, to: solid.pixels.count, by: 4) {
                let alpha = Int(clear.pixels[index + 3])
                XCTAssertEqual(solid.pixels[index + 3], 255)
                for channel in index..<(index + 3) { XCTAssertEqual(Int(clear.pixels[channel]), (Int(solid.pixels[channel]) * alpha + 127) / 255) }
            }
        }
    }

    func testCutFilesAreRejected() throws {
        for sample in samples {
            let ktx = try bytes(sample), end = (0..<4).reduce(0) { $0 | Int(ktx[80 + $1]) << ($1 * 8) } + (0..<4).reduce(0) { $0 | Int(ktx[88 + $1]) << ($1 * 8) }
            for length in 0..<min(end, ktx.count) { XCTAssertNil(GLTFKTX2.rgba(Array(ktx.prefix(length)), maxSourcePixels: 4096), "\(sample.name) \(length)") }
        }
    }

    private struct Word {
        let place: Int
        let value: UInt64
        var count = 4
    }

    private func changed(_ ktx: [UInt8], _ words: [Word]) -> [UInt8] {
        var bytes = ktx
        for word in words {
            for index in 0..<word.count { bytes[word.place + index] = UInt8(truncatingIfNeeded: word.value >> UInt64(index * 8)) }
        }
        return bytes
    }

    func testSizesThatTheDataCannotFillAreRejected() throws {
        let sizes: [(UInt64, UInt64)] = [(8192, 8192), (16384, 1), (1, 16384)], places: [UInt64] = [.max, 1 << 63, 1 << 32]
        let files = try ["everyMode", "packed", "opaque", "alpha"].map { ($0, try opened($0)) }
        onASmallStack {
            for (name, ktx) in files {
                for (width, height) in sizes {
                    let blocks: UInt64 = ((width + 3) / 4) * ((height + 3) / 4) * 16
                    let size = [Word(place: 20, value: width), Word(place: 24, value: height), Word(place: 40, value: 1)]
                    let unpacked = Word(place: 96, value: blocks, count: 8), stored = Word(place: 88, value: blocks, count: 8)
                    for words in [size, size + [unpacked], size + [unpacked, stored]] {
                        XCTAssertNil(GLTFKTX2.rgba(self.changed(ktx, words), maxSourcePixels: 64 << 20), "\(name) \(width)x\(height)")
                    }
                }
                for place in [80, 88] {
                    for value in places + [UInt64(ktx.count)] {
                        XCTAssertNil(GLTFKTX2.rgba(self.changed(ktx, [Word(place: place, value: value, count: 8)]), maxSourcePixels: 4096), "\(name) \(place) \(value)")
                    }
                }
            }
            for (name, ktx) in files.suffix(2) {
                let books = Int(ktx[64]) | Int(ktx[65]) << 8
                for (place, count) in [(0, 2), (2, 2), (4, 4), (8, 4), (12, 4)] {
                    XCTAssertNil(GLTFKTX2.rgba(self.changed(ktx, [Word(place: books + place, value: .max, count: count)]), maxSourcePixels: 4096), "\(name) \(place)")
                }
            }
        }
    }

    func testOnlyFlatUniversalTexturesAreRead() throws {
        for name in ["everyMode", "alpha"] {
            let ktx = try opened(name), description = Int(ktx[48])
            for (place, value) in [(12, 37), (20, 0), (24, 0), (28, 1), (32, 2), (36, 6), (40, 30), (44, 3), (68, 1), (84, 1), (92, 1), (description + 4, 1), (description + 12, 1)] as [(Int, UInt8)] {
                guard name == "alpha" || place != 68 else { continue }
                var changed = ktx
                changed[place] = value
                XCTAssertNil(GLTFKTX2.rgba(changed, maxSourcePixels: 4096), "\(name) \(place)")
            }
        }
    }

    func testRandomBlocksKeepTheirPixels() throws {
        let ktx = try opened("everyMode"), start = Int(ktx[80])
        var state: UInt64 = 1, pixels: [UInt8] = []
        for _ in 0..<4_000 {
            var changed = ktx
            for place in start..<(start + 16) {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                changed[place] = UInt8(truncatingIfNeeded: state >> 56)
            }
            guard let image = GLTFKTX2.rgba(changed, maxSourcePixels: 608) else { continue }
            for row in 0..<4 { pixels += image.pixels[(row * 304)..<(row * 304 + 16)] }
        }
        XCTAssertEqual(pixels.count / 64, 3856)
        XCTAssertEqual(LoomInflater.crc32(pixels[...]), 0xA4FE134A)
    }

    func testUnknownModesAndPatternsAreRejected() throws {
        let ktx = try opened("everyMode"), start = Int(ktx[80])
        func reads(_ block: [UInt8]) -> Bool {
            var changed = ktx
            changed.replaceSubrange(start..<(start + 16), with: block + [UInt8](repeating: 0, count: 16 - block.count))
            return GLTFKTX2.rgba(changed, maxSourcePixels: 608) != nil
        }
        XCTAssertFalse(reads([0x45]))
        for (code, shift, count) in [(0x1D, 20, 30), (0x03, 20, 11), (0x13, 20, 30), (0x07, 20, 19), (0x0F, 28, 30), (0x15, 29, 30)] {
            func block(_ pattern: Int) -> [UInt8] { (0..<8).map { UInt8(truncatingIfNeeded: (code | pattern << shift) >> ($0 * 8)) } }
            XCTAssertTrue(reads(block(count - 1)), "\(code)")
            XCTAssertFalse(reads(block(count)), "\(code)")
        }
    }

    func testDamagedFilesDoNotCrash() throws {
        let files = try samples.map { ($0.name, try bytes($0)) }
        onASmallStack {
            for (name, ktx) in files {
                for index in 12..<ktx.count {
                    for change: UInt8 in [1, 0x10, 0x80, 0xFF] {
                        var damaged = ktx
                        damaged[index] ^= change
                        let image = GLTFKTX2.rgba(damaged, maxSourcePixels: 4096)
                        XCTAssertEqual(image?.pixels.count, image.map { $0.width * $0.height * 4 }, "\(name) \(index)")
                    }
                }
            }
        }
    }

    private func model(_ texture: [String: Any], images: [Data], required: Bool) throws -> ModelPreviewPayload {
        let json: [String: Any] = [
            "asset": ["version": "2.0"], "extensionsUsed": ["KHR_texture_basisu"], "extensionsRequired": required ? ["KHR_texture_basisu"] : [],
            "scene": 0, "scenes": [["nodes": [0]]], "nodes": [["mesh": 0]], "meshes": [["primitives": [["attributes": ["POSITION": 0, "TEXCOORD_0": 1], "material": 0]]]],
            "materials": [["pbrMetallicRoughness": ["baseColorTexture": ["index": 0]]]], "textures": [texture],
            "images": images.map { ["uri": "data:image/ktx2;base64," + $0.base64EncodedString()] },
            "accessors": [["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3", "min": [0, 0, 0], "max": [1, 1, 0]], ["bufferView": 1, "componentType": 5126, "count": 3, "type": "VEC2"]],
            "bufferViews": [["buffer": 0, "byteLength": 36], ["buffer": 0, "byteOffset": 36, "byteLength": 24]],
            "buffers": [["byteLength": 60, "uri": "data:application/octet-stream;base64," + [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 1].reduce(into: Data()) { LoomWireBytes.append(($1 as Float).bitPattern, to: &$0) }.base64EncodedString()]],
        ]
        return try GLTFImporter.payload(from: JSONSerialization.data(withJSONObject: json))
    }

    func testAModelThatRequiresBasisTexturesLoadsThem() throws {
        for name in ["alpha", "opaque", "packed"] {
            let sample = try sample(name)
            let payload = try model(["extensions": ["KHR_texture_basisu": ["source": 0]]], images: [Data(try bytes(sample))], required: true)
            let texture = try XCTUnwrap(payload.textures.first, name)
            XCTAssertEqual([texture.width, texture.height], [sample.width, sample.height], name)
        }
    }

    func testAnUnreadableImageIsReadOnceForAllMaterials() throws {
        var writer = GLTFWriter()
        let positions = writer.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3")
        writer.meshes = [["primitives": (0..<20).map { ["attributes": ["POSITION": positions], "material": $0] }]]
        writer.nodes = [["mesh": 0]]
        writer.sceneNodes = [0]
        var root = writer.document(bufferURI: "data:application/octet-stream;base64," + writer.bin.base64EncodedString())
        root["materials"] = (0..<20).map { _ in ["pbrMetallicRoughness": ["metallicRoughnessTexture": ["index": 0]]] }
        root["textures"] = [["extensions": ["KHR_texture_basisu": ["source": 0]]]]
        root["images"] = [["uri": "damaged.ktx2"]]
        let damaged = Data(try opened("packed").dropLast(8))
        var requests = 0
        var options = GLTFImportOptions.standard
        options.resolveURI = { _ in
            requests += 1
            return damaged
        }
        let payload = try GLTFImporter.payload(from: JSONSerialization.data(withJSONObject: root), options: options)
        XCTAssertEqual(payload.meshes.count, 20)
        XCTAssertEqual(requests, 1)
    }

    func testAModelWithAnotherImageKeepsUsingIt() throws {
        let ktx = Data(try opened("opaque")), other = Data(try opened("alpha"))
        let payload = try model(["source": 1, "extensions": ["KHR_texture_basisu": ["source": 0]]], images: [ktx, other], required: false)
        XCTAssertEqual(payload.textures.map(\.width), [29])
    }
}
