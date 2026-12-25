import Foundation
import Loom3D
import LoomUI
import LoomWireBytes
import XCTest
@testable import LoomGLTF

final class GLTFDDSTests: XCTestCase {
    private let ddsName = "MSFT_texture_dds"

    private func file(_ payload: [UInt8], code: String = "DXT1", dxgi: UInt32? = nil, width: UInt32 = 4, height: UInt32 = 4, levels: UInt32 = 1) -> Data {
        var words = [UInt32](repeating: 0, count: 32)
        words[0] = 0x20534444
        words[1] = 124
        words[2] = levels > 1 ? 0xA1007 : 0x81007
        words[3] = height
        words[4] = width
        words[5] = UInt32(payload.count)
        words[7] = levels
        words[19] = 32
        words[20] = 4
        words[21] = (dxgi == nil ? code : "DX10").utf8.reversed().reduce(0) { $0 << 8 | UInt32($1) }
        words[27] = levels > 1 ? 0x401008 : 0x1000
        if let dxgi { words += [dxgi, 3, 0, 1, 0] }
        var data = Data()
        for word in words { LoomWireBytes.append(word, to: &data) }
        data.append(contentsOf: payload)
        return data
    }

    private func model(_ dds: Data) -> GLTFWriter {
        var writer = GLTFWriter()
        let p = writer.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3", minMax: true)
        let uv = writer.floats([0, 0, 1, 0, 0, 1], type: "VEC2")
        writer.meshes = [["primitives": [["attributes": ["POSITION": p, "TEXCOORD_0": uv], "material": 0]]]]
        writer.nodes = [["mesh": 0]]
        writer.sceneNodes = [0]
        writer.extensionsUsed = [ddsName]
        let view = writer.view(dds)
        writer.images = [["bufferView": view, "mimeType": "image/vnd-ms.dds"]]
        writer.textures = [["extensions": [ddsName: ["source": 0]]]]
        writer.materials = [["pbrMetallicRoughness": ["baseColorTexture": ["index": 0]]]]
        return writer
    }

    func testOnlyTextureOfModelIsDDS() throws {
        let block: [UInt8] = [0, 248, 31, 0, 228, 228, 228, 228]
        let payload = try GLTFImporter.payload(from: model(file(block)).glb())
        XCTAssertEqual(payload.materials.first?.texture, 0)
        let decoded = try XCTUnwrap(payload.textures.first)
        XCTAssertEqual([decoded.width, decoded.height], [4, 4])
        XCTAssertEqual(Array(decoded.pixels.prefix(16)), [255, 0, 0, 255, 0, 0, 255, 255, 170, 0, 85, 255, 85, 0, 170, 255])
    }

    func testTwoChannelNormalMapsGetTheirHeight() throws {
        func half(_ value: UInt8) -> [UInt8] { [value, value, 0, 0, 0, 0, 0, 0] }
        var writer = model(file(half(204) + half(128), code: "ATI2"))
        writer.materials = [["normalTexture": ["index": 0]]]
        let payload = try GLTFImporter.payload(from: writer.glb())
        XCTAssertEqual(payload.materials[0].normalTexture, 0)
        XCTAssertEqual(Array(payload.textures[0].pixels.prefix(4)), [204, 128, 229, 255])
        writer.materials = [["pbrMetallicRoughness": ["baseColorTexture": ["index": 0]]]]
        XCTAssertEqual(Array(try GLTFImporter.payload(from: writer.glb()).textures[0].pixels.prefix(4)), [204, 128, 0, 255])
    }

    private let red: [UInt8] = [0, 248, 0, 0, 0, 0, 0, 0]
    private let blue: [UInt8] = [31, 0, 0, 0, 0, 0, 0, 0]
    private let green: [UInt8] = [224, 7, 0, 0, 0, 0, 0, 0]

    private func read(_ data: Data, pixels: Int = 1024, side: Int = .max, keepsAlpha: Bool = true) -> GLTFPNG.Image? {
        GLTFDDS.rgba(Array(data), maxSourcePixels: pixels, maxDimension: side, keepsAlpha: keepsAlpha)
    }

    func testPNGSourceStillWinsAndDataURIsCanSupplyMetalAndRoughness() throws {
        let dds = file(blue)
        var writer = model(dds)
        let png = try XCTUnwrap(LoomPortablePNG.encodeRGBA(width: 1, height: 1, pixels: [0, 255, 0, 255]))
        writer.images = [["uri": "data:image/vnd-ms.dds;base64," + dds.base64EncodedString()],
                         ["uri": "data:image/png;base64," + Data(png).base64EncodedString()]]
        writer.textures[0]["source"] = 1
        writer.textures.append(["extensions": [ddsName: ["source": 0]]])
        writer.materials = [["pbrMetallicRoughness": ["baseColorTexture": ["index": 0], "metallicRoughnessTexture": ["index": 1]]]]
        let payload = try GLTFImporter.payload(from: writer.gltf())
        XCTAssertEqual(payload.textures.first?.pixels, Data([0, 255, 0, 255]))
        let material = try XCTUnwrap(payload.materials.first)
        XCTAssertEqual([material.metalness, material.roughness], [1, 1])
        XCTAssertEqual(material.finishTexture, 1)
        XCTAssertEqual(payload.textures.last?.pixels.prefix(4), Data([255, 0, 255, 255]))
    }

    func testBC1PunchThroughAndFourColorBC2() throws {
        let colors: [UInt8] = [31, 0, 0, 248, 228, 228, 228, 228]
        let first = try XCTUnwrap(read(file(colors)))
        XCTAssertEqual(Array(first.pixels.prefix(16)), [0, 0, 255, 255, 255, 0, 0, 255, 127, 0, 127, 255, 0, 0, 0, 0])
        let bc2 = [UInt8](repeating: 0xF8, count: 8) + colors
        let second = try XCTUnwrap(read(file(bc2, code: "DXT3")))
        XCTAssertEqual(Array(second.pixels.prefix(16)), [0, 0, 136, 136, 255, 0, 0, 255, 45, 0, 91, 136, 170, 0, 85, 255])
        var opaque = file(bc2, dxgi: 75)
        opaque[144] = 3
        XCTAssertEqual(read(opaque)?.pixels, read(file(bc2, dxgi: 74), keepsAlpha: false)?.pixels)
        XCTAssertEqual(read(opaque)?.pixels[3], 255)
    }

    func testBC3BC4AndBC5UseBothRamps() throws {
        let six: [UInt8] = [240, 30, 136, 198, 250, 136, 198, 250]
        let four: [UInt8] = [20, 120, 136, 198, 250, 136, 198, 250]
        let alpha: [UInt8] = [240, 30, 210, 180, 150, 120, 90, 60]
        let other: [UInt8] = [20, 120, 40, 60, 80, 100, 0, 255]
        let bc3 = try XCTUnwrap(read(file(six + red, code: "DXT5")))
        let bc4 = try XCTUnwrap(read(file(four, code: "BC4U")))
        let bc5 = try XCTUnwrap(read(file(six + four, code: "ATI2")))
        for i in 0..<8 {
            let range = (4 * i)..<(4 * i + 4)
            XCTAssertEqual(Array(bc3.pixels[range]), [alpha[i], 0, 0, alpha[i]])
            XCTAssertEqual(Array(bc4.pixels[range]), [other[i], 0, 0, 255])
            XCTAssertEqual(Array(bc5.pixels[range]), [alpha[i], other[i], 0, 255])
        }
        XCTAssertEqual(read(file(six + red, dxgi: 78))?.pixels, bc3.pixels)
        XCTAssertEqual(read(file(four, dxgi: 80))?.pixels, bc4.pixels)
        XCTAssertEqual(read(file(six + four, dxgi: 83))?.pixels, bc5.pixels)
    }

    func testEveryBC7ModeMatchesBasisUniversal() throws {
        let checksums: [UInt32] = [
            0x34BC8F29, 0x15D2B897, 0x13D09525, 0xF0AA59EB, 0xCEBE320E, 0x4812FCFF, 0x4FD31509, 0x3ADBA2C6
        ]
        for mode in checksums.indices {
            var state: UInt32 = 4567
            var blocks = [UInt8]()
            for i in 0..<1024 {
                state = state &* 1664525 &+ 1013904223
                let value = UInt8(state >> 24), prefix = UInt8(1 << mode)
                blocks.append(i % 16 == 0 ? (value & ~(prefix - 1)) | prefix : value)
            }
            let data = file(blocks, dxgi: mode % 2 == 0 ? 98 : 99, width: 32, height: 32)
            let image = try XCTUnwrap(read(data))
            XCTAssertEqual(LoomInflater.crc32(image.pixels[...]), checksums[mode], "mode \(mode)")
            try image.checkTextureSizes(Array(data), named: "BC7 mode \(mode)")
        }
    }

    func testEdgeBlocksAndMipChoiceBeforePixelLimit() throws {
        let top = red + blue + green + red
        let data = file(top + blue + green, dxgi: 72, width: 7, height: 5, levels: 3)
        let full = try XCTUnwrap(read(data))
        XCTAssertEqual([full.width, full.height], [7, 5])
        XCTAssertEqual(Array(full.pixels.suffix(16)), [0, 255, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255])
        XCTAssertNil(read(data, pixels: 34, side: 4))
        let middle = try XCTUnwrap(read(data, pixels: 6, side: 3))
        XCTAssertEqual([middle.width, middle.height], [3, 2])
        XCTAssertEqual(middle.pixels, (0..<6).flatMap { _ in [0, 0, 255, 255] as [UInt8] })
        XCTAssertEqual(read(data, pixels: 1, side: 1)?.pixels, [0, 255, 0, 255])
        try full.checkTextureSizes(Array(file(top, width: 7, height: 5)), named: "7 x 5")
    }

    func testTruncationAndUnsupportedLayoutsDropTheImage() throws {
        let data = file(red + blue, dxgi: 71, levels: 2)
        for end in 0..<data.count { XCTAssertNil(read(data.prefix(end)), "cut at \(end)") }
        let invalid: [(Int, UInt8)] = [
            (0, 0), (4, 0), (10, 128), (12, 0), (19, 1), (24, 2), (28, 4), (76, 0), (80, 0),
            (113, 2), (114, 32), (128, 70), (128, 81), (128, 95), (132, 4), (136, 4), (140, 2), (144, 2)
        ]
        for (offset, value) in invalid {
            var changed = data
            changed[offset] = value
            XCTAssertNil(read(changed), "offset \(offset), value \(value)")
        }
        XCTAssertNil(read(file(red + red, code: "DXT2")))
        let bad = file([UInt8](repeating: 0, count: 16), dxgi: 98)
        XCTAssertNil(read(bad))
        let payload = try GLTFImporter.payload(from: model(bad).glb())
        XCTAssertEqual(payload.materials.first?.texture, -1)
        XCTAssertTrue(payload.textures.isEmpty)
    }
}
