import Foundation
import XCTest
import LoomGame
import LoomCore
import LoomCompiler
@testable import LoomAsepriteImport

final class AsepriteBuilder {
    var bytes: [UInt8] = []

    func u8(_ v: Int) { bytes.append(UInt8(truncatingIfNeeded: v)) }
    func u16(_ v: Int) { u8(v); u8(v >> 8) }
    func i16(_ v: Int) { u16(v & 0xFFFF) }
    func u32(_ v: Int) { u8(v); u8(v >> 8); u8(v >> 16); u8(v >> 24) }
    func i32(_ v: Int) { u32(v) }
    func zeros(_ count: Int) { bytes.append(contentsOf: repeatElement(0, count: count)) }
    func string(_ s: String) { u16(s.utf8.count); s.utf8.forEach { u8(Int($0)) } }

    func chunk(_ type: Int, _ body: [UInt8]) {
        u32(body.count + 6)
        u16(type)
        bytes.append(contentsOf: body)
    }

    func header(frames: Int, width: Int, height: Int, depth: Int, transparentIndex: Int = 0, flags: Int = 0) {
        u32(0)
        u16(0xA5E0)
        u16(frames)
        u16(width)
        u16(height)
        u16(depth)
        u32(flags)
        u16(0)
        u32(0)
        u32(0)
        u8(transparentIndex)
        zeros(3)
        u16(0)
        zeros(2)
        zeros(4)
        zeros(4)
        zeros(84)
    }

    func frame(_ body: [UInt8], duration: Int, chunkCount: Int) -> [UInt8] {
        var out = AsepriteBuilder()
        out.bytes.append(contentsOf: [0xFA, 0xF1])
        out.u16(chunkCount)
        out.u16(duration)
        out.zeros(2)
        out.u32(0)
        out.bytes.append(contentsOf: body)
        var header = AsepriteBuilder()
        header.u32(out.bytes.count + 4)
        header.bytes.append(contentsOf: out.bytes)
        return header.bytes
    }

    func build() -> [UInt8] {
        let size = bytes.count
        for i in 0 ..< 4 {
            bytes[i] = UInt8(truncatingIfNeeded: (size >> (8 * i)) & 0xFF)
        }
        return bytes
    }
}

func layerChunk(_ name: String, visible: Bool = true) -> [UInt8] {
    let l = AsepriteBuilder()
    l.u16(visible ? 1 : 0)
    l.u16(0)
    l.u16(0)
    l.u16(4)
    l.u16(4)
    l.u16(0)
    l.u8(255)
    l.zeros(3)
    l.string(name)
    return l.bytes
}

func celChunk(type: Int, layer: Int, x: Int, y: Int, opacity: Int = 255, body: [UInt8]) -> [UInt8] {
    let c = AsepriteBuilder()
    c.u16(layer)
    c.i16(x)
    c.i16(y)
    c.u8(opacity)
    c.u16(type)
    c.i16(0)
    c.zeros(5)
    c.bytes.append(contentsOf: body)
    return c.bytes
}

func rawCel(layer: Int, x: Int = 0, y: Int = 0, opacity: Int = 255, width: Int, height: Int, pixels: [UInt8]) -> [UInt8] {
    let body = AsepriteBuilder()
    body.u16(width)
    body.u16(height)
    body.bytes.append(contentsOf: pixels)
    return celChunk(type: 0, layer: layer, x: x, y: y, opacity: opacity, body: body.bytes)
}

func compressedCel(layer: Int, x: Int = 0, y: Int = 0, opacity: Int = 255, width: Int, height: Int, zlib: [UInt8]) -> [UInt8] {
    let body = AsepriteBuilder()
    body.u16(width)
    body.u16(height)
    body.bytes.append(contentsOf: zlib)
    return celChunk(type: 2, layer: layer, x: x, y: y, opacity: opacity, body: body.bytes)
}

func linkedCel(layer: Int, x: Int = 0, y: Int = 0, opacity: Int = 255, frame: Int) -> [UInt8] {
    let body = AsepriteBuilder()
    body.u16(frame)
    return celChunk(type: 1, layer: layer, x: x, y: y, opacity: opacity, body: body.bytes)
}

func tagChunk(_ tags: [(name: String, from: Int, to: Int, direction: Int)], repeats: Int = 0) -> [UInt8] {
    let t = AsepriteBuilder()
    t.u16(tags.count)
    t.zeros(8)
    for tag in tags {
        t.u16(tag.from)
        t.u16(tag.to)
        t.u8(tag.direction)
        t.u16(repeats)
        t.zeros(6)
        t.zeros(3)
        t.u8(0)
        t.string(tag.name)
    }
    return t.bytes
}

func sliceChunk(name: String, flags: Int, count: Int = 1, _ entries: (AsepriteBuilder) -> Void) -> [UInt8] {
    let s = AsepriteBuilder()
    s.u32(count)
    s.u32(flags)
    s.u32(0)
    s.string(name)
    entries(s)
    return s.bytes
}

struct DeflateBits {
    var bytes: [UInt8] = []
    private var pending: UInt32 = 0
    private var pendingBits = 0

    mutating func bits(_ value: Int, _ count: Int) {
        pending |= UInt32(value) << UInt32(pendingBits)
        pendingBits += count
        while pendingBits >= 8 {
            bytes.append(UInt8(truncatingIfNeeded: pending))
            pending >>= 8
            pendingBits -= 8
        }
    }

    mutating func symbol(_ value: Int, _ count: Int) {
        for shift in stride(from: count - 1, through: 0, by: -1) { bits((value >> shift) & 1, 1) }
    }

    mutating func finish() -> [UInt8] {
        if pendingBits > 0 { bytes.append(UInt8(truncatingIfNeeded: pending)) }
        pending = 0
        pendingBits = 0
        return bytes
    }
}

func zlibOfZeros(_ count: Int) -> [UInt8] {
    var writer = DeflateBits()
    writer.bytes = [0x78, 0x9C]
    writer.bits(1, 1)
    writer.bits(1, 2)
    var remaining = count
    if remaining > 0 {
        writer.symbol(0x30, 8)
        remaining -= 1
    }
    while remaining >= 258 {
        writer.symbol(0xC5, 8)
        writer.bits(0, 5)
        remaining -= 258
    }
    while remaining > 0 {
        writer.symbol(0x30, 8)
        remaining -= 1
    }
    writer.symbol(0, 7)
    var out = writer.finish()
    let sum = count % 65521
    out.append(UInt8((sum >> 8) & 0xFF))
    out.append(UInt8(sum & 0xFF))
    out.append(0)
    out.append(1)
    return out
}

func asepriteFixture(_ name: String) throws -> [UInt8] {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/aseprite/\(name)")
    return Array(try Data(contentsOf: url))
}

func makeMinimalAseprite(compressedBits: Bool, linked: Bool) -> [UInt8] {
    let b = AsepriteBuilder()
    b.header(frames: 2, width: 8, height: 8, depth: 32)

    var f0 = AsepriteBuilder()
    f0.chunk(0x2004, layerChunk("skin"))
    f0.chunk(0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 255]))
    f0.chunk(0x2018, tagChunk([(name: "run", from: 0, to: 1, direction: 0)]))
    f0.chunk(0x2022, sliceChunk(name: "head", flags: 2) { s in
        s.u32(0)
        s.i32(5)
        s.i32(7)
        s.u32(10)
        s.u32(12)
        s.i32(2)
        s.i32(3)
    })

    var f1 = AsepriteBuilder()
    if linked {
        f1.chunk(0x2005, linkedCel(layer: 0, frame: 0))
    } else if compressedBits {
        f1.chunk(0x2005, compressedCel(layer: 0, x: 1, y: 1, opacity: 128, width: 2, height: 2, zlib: [120, 156, 99, 96, 64, 5, 0, 0, 16, 0, 1]))
    } else {
        f1.chunk(0x2005, rawCel(layer: 0, x: 1, y: 1, opacity: 128, width: 2, height: 2, pixels: [UInt8](repeating: 0, count: 16)))
    }

    b.bytes.append(contentsOf: b.frame(f0.bytes, duration: 100, chunkCount: 4))
    b.bytes.append(contentsOf: b.frame(f1.bytes, duration: 150, chunkCount: 1))
    return b.build()
}

func makeIndexedAseprite(transparentIndex: Int) -> [UInt8] {
    let b = AsepriteBuilder()
    b.header(frames: 1, width: 4, height: 4, depth: 8, transparentIndex: transparentIndex)
    var body = AsepriteBuilder()
    body.chunk(0x2004, layerChunk("art"))
    let palette = AsepriteBuilder()
    palette.u32(28)
    palette.u32(0)
    palette.u32(1)
    palette.zeros(8)
    palette.u16(0); palette.u8(10); palette.u8(20); palette.u8(30); palette.u8(255)
    palette.u16(0); palette.u8(40); palette.u8(50); palette.u8(60); palette.u8(255)
    body.chunk(0x2019, palette.bytes)
    body.chunk(0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: [0, 1, 1, 0]))
    b.bytes.append(contentsOf: b.frame(body.bytes, duration: 100, chunkCount: 3))
    return b.build()
}

final class LoomAsepriteImportTests: XCTestCase {
    func testParsesRawCellsLayersTagsAndSlices() throws {
        let doc = try LoomAseprite.parse(makeMinimalAseprite(compressedBits: false, linked: false))
        XCTAssertEqual(doc.width, 8)
        XCTAssertEqual(doc.height, 8)
        XCTAssertEqual(doc.depth, 32)
        XCTAssertEqual(doc.bytesPerPixel, 4)
        XCTAssertEqual(doc.frames.count, 2)
        XCTAssertEqual(doc.frames[0].duration, 100)
        XCTAssertEqual(doc.frames[1].duration, 150)
        XCTAssertEqual(doc.layers.count, 1)
        XCTAssertEqual(doc.layers[0].name, "skin")
        XCTAssertTrue(doc.layers[0].visible)
        XCTAssertEqual(doc.frames[0].cels.count, 1)
        XCTAssertEqual(doc.frames[0].cels[0].width, 2)
        XCTAssertEqual(doc.frames[0].cels[0].pixels, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 255])
        XCTAssertEqual(doc.tags.count, 1)
        XCTAssertEqual(doc.tags[0].name, "run")
        XCTAssertEqual(doc.tags[0].to, 1)
        XCTAssertEqual(doc.slices.count, 1)
        XCTAssertEqual(doc.slices[0].name, "head")
        XCTAssertEqual(doc.slices[0].pivot, LoomAsepriteDocument.Slice.Pivot(x: 2, y: 3))
        XCTAssertNil(doc.slices[0].ninePatch)
    }

    func testParsesCompressedCells() throws {
        let doc = try LoomAseprite.parse(makeMinimalAseprite(compressedBits: true, linked: false))
        XCTAssertEqual(doc.frames[1].cels[0].kind, .compressed)
        XCTAssertEqual(doc.frames[1].cels[0].pixels, [UInt8](repeating: 0, count: 16))
        XCTAssertEqual(doc.frames[1].cels[0].opacity, 128)
        XCTAssertEqual(doc.frames[1].cels[0].x, 1)
        XCTAssertEqual(doc.frames[1].cels[0].y, 1)
    }

    func testParsesLinkedCells() throws {
        let doc = try LoomAseprite.parse(makeMinimalAseprite(compressedBits: false, linked: true))
        XCTAssertEqual(doc.frames[0].cels[0].kind, .raw)
        XCTAssertEqual(doc.frames[1].cels[0].kind, .linked(frame: 0))
        XCTAssertEqual(doc.frames[1].cels[0].layer, 0)
        let frames = try doc.compositedFrames()
        XCTAssertEqual(frames[1].pixels, frames[0].pixels)
    }

    func testKeepsTransparentIndexOnlyForIndexedSprites() throws {
        XCTAssertEqual(try LoomAseprite.parse(makeIndexedAseprite(transparentIndex: 0)).transparentIndex, 0)
        XCTAssertEqual(try LoomAseprite.parse(makeIndexedAseprite(transparentIndex: 3)).transparentIndex, 3)
        XCTAssertNil(try LoomAseprite.parse(makeMinimalAseprite(compressedBits: false, linked: false)).transparentIndex)
    }

    func testRefusesTilemapCells() {
        XCTAssertThrowsError(try LoomAseprite.parse(tilemapCelFile())) { error in
            guard let e = error as? LoomAsepriteError else { return XCTFail("unexpected error \(error)") }
            XCTAssertTrue(e.message.contains("tilemap"))
        }
    }

    func testRefusesTruncatedAndBadFiles() {
        let valid = makeMinimalAseprite(compressedBits: false, linked: false)
        XCTAssertThrowsError(try LoomAseprite.parse(Array(valid.prefix(valid.count - 3))))
        var bad = valid
        bad[5] = 0x42
        XCTAssertThrowsError(try LoomAseprite.parse(bad))
        XCTAssertThrowsError(try LoomAseprite.parse(Array("hello".utf8)))
    }

    func testRefusesOversizedCanvas() {
        let b = AsepriteBuilder()
        b.header(frames: 1, width: 5000, height: 5000, depth: 32)
        XCTAssertThrowsError(try LoomAseprite.parse(b.build()))
    }

    func testRefusesTagPastTheLastFrame() {
        let b = AsepriteBuilder()
        b.header(frames: 1, width: 4, height: 4, depth: 32)
        var body = AsepriteBuilder()
        body.chunk(0x2004, layerChunk("a"))
        body.chunk(0x2005, rawCel(layer: 0, width: 1, height: 1, pixels: [1, 2, 3, 4]))
        body.chunk(0x2018, tagChunk([(name: "run", from: 0, to: 1, direction: 0)]))
        b.bytes.append(contentsOf: b.frame(body.bytes, duration: 100, chunkCount: 3))
        XCTAssertThrowsError(try LoomAseprite.parse(b.build())) { error in
            guard let e = error as? LoomAsepriteError else { return XCTFail("unexpected error \(error)") }
            XCTAssertTrue(e.message.contains("frames"))
        }
    }

    func testRefusesLinkedCelThatNamesNoEarlierCelWithPixels() throws {
        XCTAssertNoThrow(try LoomAseprite.parse(twoFrameFile(second: linkedCel(layer: 0, frame: 0))))
        XCTAssertThrowsError(try LoomAseprite.parse(twoFrameFile(second: linkedCel(layer: 0, frame: 1))))
        XCTAssertThrowsError(try LoomAseprite.parse(twoFrameFile(second: linkedCel(layer: 0, frame: 2))))

        let b = AsepriteBuilder()
        b.header(frames: 2, width: 4, height: 4, depth: 32)
        var f0 = AsepriteBuilder()
        f0.chunk(0x2004, layerChunk("a"))
        f0.chunk(0x2004, layerChunk("b"))
        f0.chunk(0x2005, rawCel(layer: 1, width: 1, height: 1, pixels: [1, 2, 3, 4]))
        var f1 = AsepriteBuilder()
        f1.chunk(0x2005, linkedCel(layer: 0, frame: 0))
        b.bytes.append(contentsOf: b.frame(f0.bytes, duration: 100, chunkCount: 3))
        b.bytes.append(contentsOf: b.frame(f1.bytes, duration: 100, chunkCount: 1))
        XCTAssertThrowsError(try LoomAseprite.parse(b.build())) { error in
            guard let e = error as? LoomAsepriteError else { return XCTFail("unexpected error \(error)") }
            XCTAssertTrue(e.message.contains("pixels"))
        }
    }

    func testRefusesSliceValuesOutOfInt32Range() {
        func file(flags: Int, width: UInt32, height: UInt32, nineWidth: UInt32 = 1, nineHeight: UInt32 = 1) -> [UInt8] {
            let b = AsepriteBuilder()
            b.header(frames: 1, width: 4, height: 4, depth: 32)
            var body = AsepriteBuilder()
            body.chunk(0x2004, layerChunk("a"))
            body.chunk(0x2022, sliceChunk(name: "big", flags: flags) { s in
                s.u32(0)
                s.i32(0)
                s.i32(0)
                s.u32(Int(width))
                s.u32(Int(height))
                if flags & 1 != 0 {
                    s.i32(0)
                    s.i32(0)
                    s.u32(Int(nineWidth))
                    s.u32(Int(nineHeight))
                }
            })
            b.bytes.append(contentsOf: b.frame(body.bytes, duration: 100, chunkCount: 2))
            return b.build()
        }
        for bytes in [
            file(flags: 0, width: 0x8000_0000, height: 4),
            file(flags: 0, width: 4, height: 0xFFFF_FFFF),
            file(flags: 1, width: 4, height: 4, nineWidth: 0x8000_0000),
            file(flags: 1, width: 4, height: 4, nineHeight: 0xFFFF_FFFF),
        ] {
            XCTAssertThrowsError(try LoomAseprite.parse(bytes)) { error in
                guard let e = error as? LoomAsepriteError else { return XCTFail("unexpected error \(error)") }
                XCTAssertTrue(e.message.contains("range"))
            }
        }
        XCTAssertNoThrow(try LoomAseprite.parse(file(flags: 1, width: 4, height: 4)))
    }

    func testRefusesACelThatUnpacksBeyondTheLimit() {
        let b = AsepriteBuilder()
        b.header(frames: 1, width: 4, height: 4, depth: 32)
        var body = AsepriteBuilder()
        body.chunk(0x2004, layerChunk("a"))
        body.chunk(0x2005, compressedCel(layer: 0, width: 4096, height: 4096, zlib: zlibOfZeros(16)))
        b.bytes.append(contentsOf: b.frame(body.bytes, duration: 100, chunkCount: 2))
        XCTAssertThrowsError(try LoomAseprite.parse(b.build())) { error in
            guard let e = error as? LoomAsepriteError else { return XCTFail("unexpected error \(error)") }
            XCTAssertTrue(e.message.contains("unpack"))
        }
    }

    func testRefusesCelsThatUnpackBeyondTheLimitTogether() {
        let b = AsepriteBuilder()
        b.header(frames: 1, width: 4, height: 4, depth: 8)
        var body = AsepriteBuilder()
        body.chunk(0x2004, layerChunk("a"))
        body.chunk(0x2005, compressedCel(layer: 0, width: 1, height: 1, zlib: zlibOfZeros(1)))
        body.chunk(0x2005, compressedCel(layer: 0, width: 4096, height: 4096, zlib: zlibOfZeros(4096 * 4096)))
        b.bytes.append(contentsOf: b.frame(body.bytes, duration: 100, chunkCount: 3))
        XCTAssertThrowsError(try LoomAseprite.parse(b.build())) { error in
            guard let e = error as? LoomAsepriteError else { return XCTFail("unexpected error \(error)") }
            XCTAssertTrue(e.message.contains("unpack"))
        }
    }

    func testSkipsBytesLeftOverInAFrame() throws {
        let b = AsepriteBuilder()
        b.header(frames: 2, width: 4, height: 4, depth: 32)
        var f0 = AsepriteBuilder()
        f0.chunk(0x2004, layerChunk("a"))
        f0.chunk(0x2005, rawCel(layer: 0, width: 1, height: 1, pixels: [1, 2, 3, 4]))
        f0.zeros(7)
        var f1 = AsepriteBuilder()
        f1.chunk(0x2005, rawCel(layer: 0, width: 1, height: 1, pixels: [5, 6, 7, 8]))
        b.bytes.append(contentsOf: b.frame(f0.bytes, duration: 100, chunkCount: 2))
        b.bytes.append(contentsOf: b.frame(f1.bytes, duration: 150, chunkCount: 1))
        let doc = try LoomAseprite.parse(b.build())
        XCTAssertEqual(doc.frames.count, 2)
        XCTAssertEqual(doc.frames[1].duration, 150)
        XCTAssertEqual(doc.frames[1].cels[0].pixels, [5, 6, 7, 8])
    }

    func testParsesAFileSavedByAseprite() throws {
        let doc = try LoomAseprite.parse(try asepriteFixture("abcd.aseprite"))
        XCTAssertEqual(doc.width, 32)
        XCTAssertEqual(doc.height, 32)
        XCTAssertEqual(doc.depth, 8)
        XCTAssertEqual(doc.transparentIndex, 0)
        XCTAssertEqual(doc.layers.map(\.name), ["a", "b", "c", "d"])
        XCTAssertEqual(doc.frames.count, 1)
        XCTAssertEqual(doc.frames[0].cels.map(\.kind), [.compressed, .compressed, .compressed, .compressed])
        XCTAssertEqual(doc.frames[0].cels.map(\.width), [5, 5, 4, 5])
        XCTAssertEqual(doc.frames[0].cels.map(\.height), [7, 9, 7, 9])
        XCTAssertEqual(doc.frames[0].cels.map(\.pixels.count), [35, 45, 28, 45])
        XCTAssertEqual(doc.palette.count, 5)
        XCTAssertEqual(try doc.compositedFrames().count, 1)
        let build = try doc.makeSpriteSheet(named: "abcd", columns: 1)
        XCTAssertEqual(build.art.width, 32)
        XCTAssertEqual(build.art.height, 32)
    }

    func testParsesALinkedCelFileSavedByAseprite() throws {
        let doc = try LoomAseprite.parse(try asepriteFixture("tags3.aseprite"))
        XCTAssertEqual(doc.frames.count, 12)
        XCTAssertEqual(doc.layers.map(\.name), ["a", "b", "c"])
        XCTAssertEqual(doc.tags.map(\.name), ["forward", "reverse", "pingpong"])
        XCTAssertEqual(doc.tags.map(\.direction), [.forward, .reverse, .pingPong])
        XCTAssertEqual(doc.frames[1].cels[0].kind, .linked(frame: 0))
        XCTAssertEqual(doc.frames[8].cels[1].kind, .linked(frame: 7))
        XCTAssertEqual(try doc.compositedFrames().count, 12)
        let build = try doc.makeSpriteSheet(named: "tags3", columns: 4)
        XCTAssertEqual(build.sheet.clips.map(\.name), ["forward", "reverse", "pingpong"])
    }

    func testCutsAndFlipsEveryByteOfARealFile() throws {
        let file = try asepriteFixture("abcd.aseprite")
        for length in 0 ..< file.count {
            XCTAssertThrowsError(try LoomAseprite.parse(Array(file.prefix(length))))
        }
        for index in file.indices {
            for bit in 0 ..< 8 {
                var flipped = file
                flipped[index] ^= UInt8(1 << bit)
                _ = try? LoomAseprite.parse(flipped)
            }
        }
    }

    private func twoFrameFile(second: [UInt8]) -> [UInt8] {
        let b = AsepriteBuilder()
        b.header(frames: 2, width: 4, height: 4, depth: 32)
        var f0 = AsepriteBuilder()
        f0.chunk(0x2004, layerChunk("a"))
        f0.chunk(0x2005, rawCel(layer: 0, width: 1, height: 1, pixels: [1, 2, 3, 4]))
        var f1 = AsepriteBuilder()
        f1.chunk(0x2005, second)
        b.bytes.append(contentsOf: b.frame(f0.bytes, duration: 100, chunkCount: 2))
        b.bytes.append(contentsOf: b.frame(f1.bytes, duration: 100, chunkCount: 1))
        return b.build()
    }

    private func tilemapCelFile() -> [UInt8] {
        let b = AsepriteBuilder()
        b.header(frames: 1, width: 8, height: 8, depth: 32)
        var chunks = AsepriteBuilder()
        chunks.chunk(0x2004, layerChunk("skin"))
        chunks.chunk(0x2005, celChunk(type: 3, layer: 0, x: 0, y: 0, body: []))
        b.bytes.append(contentsOf: b.frame(chunks.bytes, duration: 100, chunkCount: 2))
        return b.build()
    }
}

func makeStackedAseprite() -> [UInt8] {
    func solid(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8, _ n: Int) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(n * 4)
        for _ in 0 ..< n { out.append(r); out.append(g); out.append(b); out.append(a) }
        return out
    }
    let b = AsepriteBuilder()
    b.header(frames: 2, width: 4, height: 4, depth: 32)
    var f0 = AsepriteBuilder()
    f0.chunk(0x2004, layerChunk("bg"))
    f0.chunk(0x2004, layerChunk("fg"))
    f0.chunk(0x2005, rawCel(layer: 0, width: 4, height: 4, pixels: solid(255, 0, 0, 255, 16)))
    f0.chunk(0x2005, rawCel(layer: 1, width: 2, height: 2, pixels: solid(0, 0, 255, 128, 4)))
    f0.chunk(0x2018, tagChunk([(name: "run", from: 0, to: 1, direction: 0)]))
    var f1 = AsepriteBuilder()
    f1.chunk(0x2005, rawCel(layer: 0, width: 4, height: 4, pixels: solid(0, 255, 0, 255, 16)))
    b.bytes.append(contentsOf: b.frame(f0.bytes, duration: 100, chunkCount: 5))
    b.bytes.append(contentsOf: b.frame(f1.bytes, duration: 100, chunkCount: 1))
    return b.build()
}

final class LoomAsepriteCompositorTests: XCTestCase {
    func testCompositesLayersInOrderWithOpacity() throws {
        let doc = try LoomAseprite.parse(makeStackedAseprite())
        let frames = try doc.compositedFrames()
        XCTAssertEqual(frames.count, 2)
        func px(_ f: [UInt8], _ x: Int, _ y: Int) -> [UInt8] {
            let i = (y * 4 + x) * 4
            return [f[i], f[i + 1], f[i + 2], f[i + 3]]
        }
        XCTAssertEqual(px(frames[0].pixels, 0, 0), [127, 0, 128, 255])
        XCTAssertEqual(px(frames[0].pixels, 2, 2), [255, 0, 0, 255])
        XCTAssertEqual(px(frames[1].pixels, 0, 0), [0, 255, 0, 255])
    }

    func testBuildsSpriteSheetWithTagClips() throws {
        let doc = try LoomAseprite.parse(makeStackedAseprite())
        let build = try doc.makeSpriteSheet(named: "hero", columns: 2)
        XCTAssertEqual(build.sheet.frameWidth, 4)
        XCTAssertEqual(build.sheet.frameHeight, 4)
        XCTAssertEqual(build.sheet.columns, 2)
        XCTAssertEqual(build.art.width, 8)
        XCTAssertEqual(build.art.height, 4)
        XCTAssertEqual(build.art.palette.count, 4)
        XCTAssertEqual(build.art.indices.count, 32)
        let clip = build.sheet.clips.first { $0.name == "run" }
        XCTAssertEqual(clip?.frames, [0, 1])
        XCTAssertEqual(build.sheet.clips.count, 1)
    }

    func testClipsCarryTheDurationOfEveryFrame() throws {
        func held(tags: (Int, [UInt8])?) throws -> LoomSpriteSheet {
            let b = AsepriteBuilder()
            b.header(frames: 2, width: 2, height: 2, depth: 32)
            let first = AsepriteBuilder()
            first.chunk(0x2004, layerChunk("a"))
            first.chunk(0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: Array(repeating: [UInt8(255), 0, 0, 255], count: 4).flatMap { $0 }))
            if let tags { first.chunk(tags.0, tags.1) }
            let second = AsepriteBuilder()
            second.chunk(0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: Array(repeating: [UInt8(0), 255, 0, 255], count: 4).flatMap { $0 }))
            b.bytes += b.frame(first.bytes, duration: 100, chunkCount: tags == nil ? 2 : 3)
            b.bytes += b.frame(second.bytes, duration: 250, chunkCount: 1)
            return try LoomAseprite.parse(b.build()).makeSpriteSheet(named: "hero", columns: 2).sheet
        }
        let run = try XCTUnwrap(try held(tags: (0x2018, tagChunk([(name: "run", from: 0, to: 1, direction: 0)]))).clips.first)
        XCTAssertEqual(run.name, "run")
        XCTAssertEqual(run.frames, [0, 1])
        XCTAssertEqual(run.holds, [0.1, 0.25])
        XCTAssertEqual(run.fps, 1000.0 / 175.0, accuracy: 0.001)
        XCTAssertTrue(run.loop)

        let twice = try XCTUnwrap(try held(tags: (0x2018, tagChunk([(name: "twice", from: 0, to: 1, direction: 0)], repeats: 2))).clips.first)
        XCTAssertEqual(twice.frames, [0, 1, 0, 1])
        XCTAssertEqual(twice.holds, [0.1, 0.25, 0.1, 0.25])
        XCTAssertFalse(twice.loop)

        let plain = try XCTUnwrap(try held(tags: nil).clips.first)
        XCTAssertEqual(plain.name, "default")
        XCTAssertEqual(plain.frames, [0, 1])
        XCTAssertEqual(plain.holds, [0.1, 0.25])
    }

    func testRefusesFramesThatCompositeBeyondTheLimit() throws {
        let b = AsepriteBuilder()
        b.header(frames: 5, width: 4096, height: 4096, depth: 8)
        for index in 0 ..< 5 {
            var body = AsepriteBuilder()
            if index == 0 { body.chunk(0x2004, layerChunk("a")) }
            body.chunk(0x2005, rawCel(layer: 0, width: 1, height: 1, pixels: [1]))
            b.bytes.append(contentsOf: b.frame(body.bytes, duration: 100, chunkCount: index == 0 ? 2 : 1))
        }
        let doc = try LoomAseprite.parse(b.build())
        XCTAssertThrowsError(try doc.compositedFrames()) { error in
            guard let e = error as? LoomAsepriteError else { return XCTFail("unexpected error \(error)") }
            XCTAssertTrue(e.message.contains("composite"))
        }
    }

    func testRefusesMoreThanSixtyColors() throws {
        let b = AsepriteBuilder()
        b.header(frames: 1, width: 8, height: 8, depth: 32)
        var f0 = AsepriteBuilder()
        f0.chunk(0x2004, layerChunk("many"))
        var pixels: [UInt8] = []
        for i in 0 ..< 64 {
            pixels.append(UInt8(i))
            pixels.append(UInt8(64 + i))
            pixels.append(UInt8(128 + i))
            pixels.append(255)
        }
        f0.chunk(0x2005, rawCel(layer: 0, width: 8, height: 8, pixels: pixels))
        b.bytes.append(contentsOf: b.frame(f0.bytes, duration: 100, chunkCount: 2))
        let doc = try LoomAseprite.parse(b.build())
        XCTAssertThrowsError(try doc.makeSpriteSheet(named: "tooMany", columns: 1)) { error in
            guard let e = error as? LoomAsepriteError else { return XCTFail("unexpected \(error)") }
            XCTAssertTrue(e.message.contains("colours"))
        }
    }

    func testCompilesSpriteSheetFromAsepriteThroughCompiler() throws {
        let bytes = makeStackedAseprite()
        let modules: LoomModuleResolver = { _, _ in
            LoomModuleSource(id: "hero.aseprite", text: "", bytes: bytes)
        }
        let document = try LoomCompiler.compile("""
        spritesheet hero(aseprite: "hero.aseprite")
        VStack {
            Sprite("hero", clip: "run", scale: 1)
        }
        """, modules: modules, sourceID: "main.loom")
        XCTAssertNotNil(document)
    }
}

final class LoomAsepriteLimitsTests: XCTestCase {
    func testBlendsEveryModeOfOpaqueLayers() throws {
        let below: [UInt8] = [251, 255, 146], above: [UInt8] = [5, 153, 91]
        let expected: [(Int, [UInt8])] = [
            (0, [5, 153, 91]), (1, [5, 153, 52]), (2, [251, 255, 185]), (3, [247, 255, 115]),
            (4, [5, 153, 91]), (5, [251, 255, 146]), (6, [255, 255, 227]), (7, [51, 255, 0]),
            (8, [10, 255, 104]), (9, [247, 255, 128]), (10, [246, 102, 55]), (11, [246, 102, 133]),
            (12, [217, 255, 239]), (13, [251, 255, 146]), (14, [217, 255, 239]), (15, [111, 115, 6]),
            (16, [255, 255, 237]), (17, [246, 102, 55]), (18, [255, 255, 255]),
        ]
        for (mode, color) in expected {
            let bytes = file([layer("below"), layer("above", blend: mode),
                              (0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: Array(repeating: below + [255], count: 4).flatMap { $0 })),
                              (0x2005, rawCel(layer: 1, width: 2, height: 2, pixels: Array(repeating: above + [255], count: 4).flatMap { $0 }))])
            XCTAssertEqual(try pixels(bytes)[0], color + [255], "blend mode \(mode)")
        }
    }

    func testTheColorModesOfAGrayPictureAreNormalAsInAseprite() throws {
        func gray(_ mode: Int) throws -> [UInt8] {
            try pixels(file(depth: 16, [layer("below"), layer("above", blend: mode),
                                        (0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: Array(repeating: [200, 255], count: 4).flatMap { $0 })),
                                        (0x2005, rawCel(layer: 1, width: 2, height: 2, pixels: Array(repeating: [100, 255], count: 4).flatMap { $0 }))]))[0]
        }
        for mode in 12 ... 15 { XCTAssertEqual(try gray(mode), [100, 100, 100, 255], "blend mode \(mode)") }
        XCTAssertEqual(try gray(1), [78, 78, 78, 255])
    }

    func testBlendModesAtTheirEnds() throws {
        let cases: [(Int, [UInt8], [UInt8], [UInt8])] = [
            (6, [0, 0, 0], [255, 255, 255], [0, 0, 0]),
            (7, [255, 255, 255], [0, 0, 0], [255, 255, 255]),
            (18, [0, 0, 0], [0, 0, 0], [0, 0, 0]),
            (18, [204, 204, 204], [51, 51, 51], [255, 255, 255]),
            (16, [204, 204, 204], [102, 102, 102], [255, 255, 255]),
            (17, [51, 51, 51], [204, 204, 204], [0, 0, 0]),
        ]
        for (mode, below, above, color) in cases {
            let bytes = file([layer("below"), layer("above", blend: mode),
                              (0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: Array(repeating: below + [255], count: 4).flatMap { $0 })),
                              (0x2005, rawCel(layer: 1, width: 2, height: 2, pixels: Array(repeating: above + [255], count: 4).flatMap { $0 }))])
            XCTAssertEqual(try pixels(bytes)[0], color + [255], "blend mode \(mode) of \(below) and \(above)")
        }
    }

    func testBlendFoldsIntoATranslucentBackdrop() throws {
        let bytes = file(flags: 1, [layer("below", opacity: 128), layer("above", blend: 1),
                          (0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: Array(repeating: [204, 102, 51, 255], count: 4).flatMap { $0 })),
                          (0x2005, rawCel(layer: 1, width: 2, height: 2, pixels: Array(repeating: [102, 204, 153, 255], count: 4).flatMap { $0 }))])
        XCTAssertEqual(try pixels(bytes)[0], [92, 143, 92, 255])
    }

    func testBlendUsesTheAlphaOfTheCel() throws {
        func blended(celOpacity: Int, layerOpacity: Int) throws -> [UInt8] {
            let bytes = file(flags: 1, [layer("below"), layer("above", blend: 1, opacity: layerOpacity),
                              (0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: Array(repeating: [204, 102, 51, 255], count: 4).flatMap { $0 })),
                              (0x2005, rawCel(layer: 1, opacity: celOpacity, width: 2, height: 2, pixels: Array(repeating: [102, 204, 153, 255], count: 4).flatMap { $0 }))])
            return try pixels(bytes)[0]
        }
        XCTAssertEqual(try blended(celOpacity: 255, layerOpacity: 255), [82, 82, 31, 255])
        XCTAssertEqual(try blended(celOpacity: 128, layerOpacity: 255), [143, 92, 41, 255])
        XCTAssertEqual(try blended(celOpacity: 255, layerOpacity: 128), [143, 92, 41, 255])
    }

    func testBlendsThePictureOfAGroup() throws {
        let below: [UInt8] = [251, 255, 146], above: [UInt8] = [5, 153, 91]
        let bytes = file(flags: 3, [layer("below"), layer("group", group: true, blend: 1), layer("above", level: 1),
                          (0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: Array(repeating: below + [255], count: 4).flatMap { $0 })),
                          (0x2005, rawCel(layer: 2, width: 2, height: 2, pixels: Array(repeating: above + [255], count: 4).flatMap { $0 }))])
        XCTAssertEqual(try pixels(bytes)[0], [5, 153, 52, 255])
        let plain = file(flags: 3, [layer("below"), layer("group", group: true), layer("above", level: 1),
                          (0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: Array(repeating: below + [255], count: 4).flatMap { $0 })),
                          (0x2005, rawCel(layer: 2, width: 2, height: 2, pixels: Array(repeating: above + [255], count: 4).flatMap { $0 }))])
        XCTAssertEqual(try pixels(plain)[0], above + [255])
    }

    func testABlendModeInsideANormalGroupBlendsWithTheGroupAlone() throws {
        let below: [UInt8] = [128, 64, 32], above: [UInt8] = [255, 0, 255]
        func stack(flags: Int) throws -> [UInt8] {
            try pixels(file(flags: flags, [layer("below"), layer("group", group: true), layer("mul", level: 1, blend: 1),
                              (0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: Array(repeating: below + [255], count: 4).flatMap { $0 })),
                              (0x2005, rawCel(layer: 2, width: 2, height: 2, pixels: Array(repeating: above + [255], count: 4).flatMap { $0 }))]))[0]
        }
        XCTAssertEqual(try stack(flags: 3), [255, 0, 255, 255])
        XCTAssertEqual(try stack(flags: 1), [128, 0, 32, 255])
    }

    func testRefusesAnUnknownBlendMode() {
        XCTAssertThrowsError(try pixels(file([layer("a", blend: 19), (0x2005, redCel)])))
        XCTAssertThrowsError(try pixels(file([layer("a", blend: 60), (0x2005, redCel)])))
    }

    private func file(depth: Int = 32, side: Int = 2, frames: Int = 1, flags: Int = 0, transparentIndex: Int = 0, _ chunks: [(Int, [UInt8])]) -> [UInt8] {
        let b = AsepriteBuilder()
        b.header(frames: frames, width: side, height: side, depth: depth, transparentIndex: transparentIndex, flags: flags)
        for index in 0 ..< frames {
            let body = AsepriteBuilder()
            if index == 0 { for (type, bytes) in chunks { body.chunk(type, bytes) } }
            b.bytes += b.frame(body.bytes, duration: 100, chunkCount: index == 0 ? chunks.count : 0)
        }
        return b.build()
    }

    private func layer(_ name: String, flags: Int = 1, group: Bool = false, level: Int = 0, blend: Int = 0, opacity: Int = 255) -> (Int, [UInt8]) {
        let l = AsepriteBuilder()
        [flags, group ? 1 : 0, level, 0, 0, blend].forEach(l.u16)
        l.u8(opacity)
        l.zeros(3)
        l.string(name)
        return (0x2004, l.bytes)
    }

    private func palette(first: Int, _ colors: [[Int]], last: Int? = nil) -> (Int, [UInt8]) {
        let p = AsepriteBuilder()
        [colors.count, first, last ?? first + colors.count - 1].forEach(p.u32)
        p.zeros(8)
        for color in colors { p.u16(0); color.forEach(p.u8) }
        return (0x2019, p.bytes)
    }

    private func pixels(_ bytes: [UInt8]) throws -> [[UInt8]] {
        let all = try LoomAseprite.parse(bytes).compositedFrames()[0].pixels
        return stride(from: 0, to: all.count, by: 4).map { Array(all[$0 ..< $0 + 4]) }
    }

    private let red: [UInt8] = [255, 0, 0, 255]
    private var redCel: [UInt8] { rawCel(layer: 0, width: 2, height: 2, pixels: [red, red, red, red].flatMap { $0 }) }

    func testRefusesAPaletteEntryFarOutside() {
        for first in [70_000, 4_294_967_295] {
            XCTAssertThrowsError(try LoomAseprite.parse(file([palette(first: first, [[1, 2, 3, 255]])])))
        }
        XCTAssertThrowsError(try LoomAseprite.parse(file([palette(first: 9, [[1, 2, 3, 255]], last: 8)])))
    }

    func testPingPongTagsOfEveryLength() throws {
        for (length, there, back) in [(1, [0], [0]), (2, [0, 1], [1, 0]), (4, [0, 1, 2, 3, 2, 1], [3, 2, 1, 0, 1, 2])] as [(Int, [Int32], [Int32])] {
            for (direction, expected) in [(2, there), (3, back)] {
                let bytes = file(frames: length, [layer("a"), (0x2005, redCel), (0x2018, tagChunk([(name: "t", from: 0, to: length - 1, direction: direction)]))])
                XCTAssertEqual(try LoomAseprite.parse(bytes).makeSpriteSheet(named: "a").sheet.clips.map(\.frames), [expected])
            }
        }
    }

    func testATagPlaysAsOftenAsItsRepeatCountAndStops() throws {
        func clip(_ length: Int, _ direction: Int, _ repeats: Int) throws -> LoomSpriteClip {
            let tag = tagChunk([(name: "t", from: 0, to: length - 1, direction: direction)], repeats: repeats)
            return try LoomAseprite.parse(file(frames: length, [layer("a"), (0x2005, redCel), (0x2018, tag)])).makeSpriteSheet(named: "a").sheet.clips[0]
        }
        let cases: [(length: Int, direction: Int, repeats: Int, frames: [Int32])] = [
            (3, 0, 1, [0, 1, 2]), (2, 0, 2, [0, 1, 0, 1]), (4, 1, 2, [3, 2, 1, 0, 3, 2, 1, 0]),
            (3, 2, 1, [0, 1, 2]), (2, 2, 2, [0, 1, 0]), (2, 2, 3, [0, 1, 0, 1]), (4, 2, 2, [0, 1, 2, 3, 2, 1, 0]), (3, 2, 3, [0, 1, 2, 1, 0, 1, 2]),
            (4, 3, 1, [3, 2, 1, 0]), (4, 3, 2, [3, 2, 1, 0, 1, 2, 3]), (1, 2, 3, [0, 0, 0]),
        ]
        for (length, direction, repeats, frames) in cases {
            let clip = try clip(length, direction, repeats)
            XCTAssertEqual(clip.frames, frames, "\(length) frames, direction \(direction), \(repeats) times")
            XCTAssertFalse(clip.loop)
            let sheet = LoomSpriteSheet(image: "a", frameWidth: 2, frameHeight: 2, columns: 1, clips: [clip])
            var player = LoomSpriteAnimator(clip: 0), ends = 0
            for _ in 0 ..< 200 { player.advance(0.05, sheet: sheet, event: { _, _ in }, ended: { _ in ends += 1 }) }
            XCTAssertEqual(ends, 1)
            XCTAssertEqual(player.index, frames.count - 1)
        }
        for direction in 0 ... 3 { XCTAssertTrue(try clip(3, direction, 0).loop) }
        XCTAssertEqual(try clip(2, 0, 65_535).frames.count, LoomSpriteSheet.maxFramesPerClip)
        XCTAssertEqual(try clip(3, 2, 65_535).frames.count, 255)
    }

    func testLayersKeepTheirOpacityAndHiddenGroupsHideWhatIsInside() throws {
        XCTAssertEqual(try pixels(file(flags: 1, [layer("a", opacity: 128), (0x2005, redCel)]))[0], [255, 0, 0, 128])
        XCTAssertEqual(try pixels(file([layer("a", opacity: 128), (0x2005, redCel)]))[0], red)
        let inside = rawCel(layer: 1, width: 1, height: 1, pixels: red), after = rawCel(layer: 2, x: 1, width: 1, height: 1, pixels: red)
        for (flags, shown) in [(1, red), (0, [0, 0, 0, 0])] {
            let bytes = file([layer("group", flags: flags, group: true), layer("in", level: 1), layer("after"), (0x2005, inside), (0x2005, after)])
            XCTAssertEqual(try Array(pixels(bytes)[0 ... 1]), [shown, red])
        }
        XCTAssertEqual(try pixels(file([layer("reference", flags: 65), (0x2005, redCel)]))[0], [0, 0, 0, 0])
        XCTAssertEqual(try pixels(file([layer("a", blend: 1), (0x2005, redCel)]))[0], red)
    }

    private func cel(_ layer: Int, _ color: [UInt8], zIndex: Int = 0) -> (Int, [UInt8]) {
        var bytes = rawCel(layer: layer, width: 2, height: 2, pixels: [color, color, color, color].flatMap { $0 })
        bytes[9] = UInt8(zIndex)
        return (0x2005, bytes)
    }

    func testATranslucentGroupIsDrawnAsOnePicture() throws {
        let green: [UInt8] = [0, 255, 0, 255], blue: [UInt8] = [0, 0, 255, 255], half = Float(128) / 255
        func stack(flags: Int, opacity: Int = 128, inner: Int = 255, shown: Int = 1) throws -> [UInt8] {
            try pixels(file(flags: flags, [
                layer("below"), layer("group", flags: shown, group: true, opacity: opacity), layer("a", level: 1),
                layer("inner", group: true, level: 1, opacity: inner), layer("b", level: 2), cel(0, green), cel(2, red), cel(4, blue),
            ]))[0]
        }
        XCTAssertEqual(try stack(flags: 3), normalBlend(blue, over: green, opacity: half))
        let inside = normalBlend(blue, over: red, opacity: half)
        XCTAssertEqual(try stack(flags: 3, inner: 128), normalBlend(inside, over: green, opacity: half))
        XCTAssertEqual(try stack(flags: 3, opacity: 255, inner: 128), inside)
        XCTAssertEqual(try stack(flags: 3, opacity: 0), green)
        XCTAssertEqual(try stack(flags: 3, shown: 0), green)
        for flags in [0, 1, 2] {
            for opacity in [0, 128] { XCTAssertEqual(try stack(flags: flags, opacity: opacity), blue, "flags \(flags), opacity \(opacity)") }
        }
    }

    func testAZIndexStaysInsideAGroupThatIsAPicture() throws {
        let blue: [UInt8] = [0, 0, 255, 255], green: [UInt8] = [0, 255, 0, 255]
        func top(flags: Int, after: Int = 255) throws -> [UInt8] {
            try pixels(file(flags: flags, [
                layer("group", group: true), layer("a", level: 1), layer("b", level: 1), layer("after", opacity: after),
                cel(1, red, zIndex: 5), cel(2, blue), cel(3, green),
            ]))[0]
        }
        XCTAssertEqual(try top(flags: 3), green)
        XCTAssertEqual(try top(flags: 3, after: 0), red)
        XCTAssertEqual(try top(flags: 1), red)
    }

    func testAGroupTakesItsBlendModeOnlyWhereItIsAPicture() throws {
        func build(flags: Int, blend: Int = 1, _ chunks: [(Int, [UInt8])]) throws -> [UInt8] {
            try pixels(file(flags: flags, [layer("group", group: true, blend: blend), layer("a", level: 1)] + chunks))[0]
        }
        XCTAssertEqual(try build(flags: 1, [cel(1, red)]), red)
        XCTAssertEqual(try build(flags: 3, []), [0, 0, 0, 0])
        XCTAssertEqual(try build(flags: 3, [cel(1, red)]), red)
        XCTAssertEqual(try build(flags: 1, blend: 19, [cel(1, red)]), red)
        XCTAssertThrowsError(try build(flags: 3, blend: 19, [cel(1, red)])) { XCTAssertTrue("\($0)".contains("blend mode 19"), "\($0)") }
    }

    func testRefusesTooManyTranslucentGroupsOnALargeCanvas() throws {
        func groups(_ count: Int, opacity: Int) -> [UInt8] {
            let nested = (0 ..< count).map { layer("g", group: true, level: $0, opacity: opacity) }
            return file(side: 4096, flags: 3, nested + [layer("a", level: count), cel(count, red)])
        }
        XCTAssertThrowsError(try LoomAseprite.parse(groups(5, opacity: 254)).compositedFrames()) { XCTAssertTrue("\($0)".contains("cover more"), "\($0)") }
        XCTAssertNoThrow(try LoomAseprite.parse(groups(5, opacity: 255)).compositedFrames())
    }

    func testAFileWithoutTagsPlaysAllItsFrames() throws {
        func clips(_ frames: Int) throws -> [LoomSpriteClip] {
            try LoomAseprite.parse(file(frames: frames, [layer("a"), (0x2005, redCel)])).makeSpriteSheet(named: "a").sheet.clips
        }
        XCTAssertEqual(try clips(1), [LoomSpriteClip(name: "default", frames: [0], fps: 0)])
        XCTAssertEqual(try clips(3), [LoomSpriteClip(name: "default", frames: [0, 1, 2], fps: 10)])
        XCTAssertEqual(try clips(300).map(\.frames.count), [LoomSpriteSheet.maxFramesPerClip])
    }

    func testTheTransparentIndexIsClearExceptInABackground() throws {
        let cel = (0x2005, rawCel(layer: 0, width: 2, height: 2, pixels: [0, 1, 2, 1])), colors = [[9, 9, 9, 255], [0, 0, 0, 0], [7, 8, 9, 255]]
        XCTAssertEqual(try pixels(file(depth: 8, [layer("a"), palette(first: 0, colors), cel])), [[0, 0, 0, 0], [0, 0, 0, 0], [7, 8, 9, 255], [0, 0, 0, 0]])
        XCTAssertEqual(try pixels(file(depth: 8, [layer("a", flags: 9), palette(first: 0, colors), cel]))[0], [9, 9, 9, 255])
        XCTAssertEqual(try pixels(file(depth: 8, transparentIndex: 2, [layer("a"), palette(first: 0, colors), cel])), [[9, 9, 9, 255], [0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0]])
    }

    func testReadsTheOldPaletteOnlyWithoutANewOne() throws {
        let old = (0x0004, [2, 0, 0, 1, 9, 9, 9, 0, 1, 1, 2, 3] as [UInt8]), cel = (0x2005, rawCel(layer: 0, width: 1, height: 1, pixels: [1]))
        XCTAssertEqual(try pixels(file(depth: 8, [layer("a"), old, cel]))[0], [1, 2, 3, 255])
        XCTAssertEqual(try pixels(file(depth: 8, [layer("a"), palette(first: 0, [[0, 0, 0, 0], [5, 6, 7, 255]]), old, cel]))[0], [5, 6, 7, 255])
        XCTAssertThrowsError(try LoomAseprite.parse(file(depth: 8, [(0x0004, [2, 0, 255, 0] + [UInt8](repeating: 1, count: 768) + [0, 1, 1, 1, 1])])))
    }

    func testRefusesPicturesTooLargeToCompose() throws {
        XCTAssertThrowsError(try LoomAseprite.parse(file(side: 4096, frames: 5, [layer("a")])).compositedFrames())
        XCTAssertThrowsError(try LoomAseprite.parse(file(side: 4096, frames: 4096, [layer("a")])).makeSpriteSheet(named: "a", columns: 64, frameWidth: 1, frameHeight: 1))
        let large = (0x2005, compressedCel(layer: 0, width: 2048, height: 2048, zlib: zlibOfZeros(1 << 24)))
        let link = AsepriteBuilder(), bytes = AsepriteBuilder()
        for _ in 0 ..< 17 { link.chunk(0x2005, linkedCel(layer: 0, frame: 0)) }
        bytes.header(frames: 2, width: 2, height: 2, depth: 32)
        let first = AsepriteBuilder()
        first.chunk(0x2004, layer("a").1)
        first.chunk(large.0, large.1)
        bytes.bytes += bytes.frame(first.bytes, duration: 100, chunkCount: 2) + bytes.frame(link.bytes, duration: 100, chunkCount: 17)
        XCTAssertThrowsError(try LoomAseprite.parse(bytes.build()).compositedFrames())
    }

    func testAFrameLargerThanTheCanvasIsClearOutside() throws {
        let art = try LoomAseprite.parse(file([layer("a"), (0x2005, redCel)])).makeSpriteSheet(named: "a", frameWidth: 3, frameHeight: 3).art
        XCTAssertEqual(art.indices, [1, 1, 0, 1, 1, 0, 0, 0, 0])
    }

    func testBlendsPairsOfAlphasWithTheNormalFormula() throws {
        let side = 128
        for opacity in [255, 128, 1, 0] {
            var below: [UInt8] = [], above: [UInt8] = []
            for y in 0 ..< side {
                for x in 0 ..< side {
                    below += [UInt8(x), UInt8(y), UInt8(x ^ y), UInt8(y * 255 / 127)]
                    above += [UInt8(y), UInt8(255 - x), UInt8(x & y), UInt8(x * 255 / 127)]
                }
            }
            let bytes = file(side: side, [
                layer("below"), layer("above"),
                (0x2005, rawCel(layer: 0, width: side, height: side, pixels: below)),
                (0x2005, rawCel(layer: 1, opacity: opacity, width: side, height: side, pixels: above)),
            ])
            let blended = try LoomAseprite.parse(bytes).compositedFrames()[0].pixels
            var expected: [UInt8] = []
            for i in stride(from: 0, to: below.count, by: 4) {
                expected += normalBlend(Array(above[i ..< i + 4]), over: below[i + 3] == 0 ? [0, 0, 0, 0] : Array(below[i ..< i + 4]), opacity: Float(opacity) / 255)
            }
            XCTAssertTrue(blended == expected, "opacity \(opacity)")
        }
    }

    private func normalBlend(_ source: [UInt8], over backdrop: [UInt8], opacity: Float) -> [UInt8] {
        let sourceAlpha = Float(source[3]) * opacity / 255, backdropAlpha = Float(backdrop[3]) / 255
        let alpha = sourceAlpha + backdropAlpha * (1 - sourceAlpha)
        guard source[3] > 0, alpha > 0 else { return backdrop }
        return (0 ..< 3).map { UInt8((Float(source[$0]) * sourceAlpha + Float(backdrop[$0]) * backdropAlpha * (1 - sourceAlpha)) / alpha + 0.5) } + [UInt8(alpha * 255 + 0.5)]
    }

    func testCelsAreCutAtEveryEdgeOfTheCanvas() throws {
        let colors = (1 ... 9).map { UInt8($0) }
        for y in -4 ... 3 {
            for x in -4 ... 3 {
                let bytes = file(depth: 8, side: 2, [
                    layer("a"), palette(first: 0, (0 ... 9).map { [$0, 0, 0, 255] }),
                    (0x2005, rawCel(layer: 0, x: x, y: y, width: 3, height: 3, pixels: colors)),
                ])
                let expected = [(0, 0), (1, 0), (0, 1), (1, 1)].map { px, py -> UInt8 in
                    let column = px - x, row = py - y
                    return (0 ..< 3).contains(column) && (0 ..< 3).contains(row) ? colors[row * 3 + column] : 0
                }
                XCTAssertEqual(try pixels(bytes).map { $0[0] }, expected, "\(x), \(y)")
            }
        }
    }

    func testCountsEveryColourOfASheetAndSortsThem() throws {
        func sheet(_ count: Int) throws -> LoomPixelArt {
            let pixels = (0 ..< 100).flatMap { i -> [UInt8] in [UInt8(255 - i % count), 7, 9, 255] }
            return try LoomAseprite.parse(file(side: 10, [layer("a"), (0x2005, rawCel(layer: 0, width: 10, height: 10, pixels: pixels))])).makeSpriteSheet(named: "a").art
        }
        let art = try sheet(60)
        XCTAssertEqual(art.palette, [0] + (196 ... 255).map { UInt32($0) << 24 | 0x0709FF })
        XCTAssertEqual(art.indices, (0 ..< 100).map { UInt8(60 - $0 % 60) })
        XCTAssertThrowsError(try sheet(100)) { error in
            XCTAssertTrue("\(error)".contains("has 100 colours"), "\(error)")
        }
    }

    private func scalarBlend(_ source: [UInt8], over backdrop: [UInt8], opacity: Float, mode: Int) -> [UInt8] {
        guard source[3] > 0, opacity > 0 else { return backdrop }
        let sa = Float(source[3]) * opacity / 255.0
        let da = Float(backdrop[3]) / 255.0
        let alpha = sa + da * (1 - sa)
        guard alpha > 0 else { return backdrop }
        if mode == 0 {
            return (0 ..< 3).map { UInt8((Float(source[$0]) * sa + Float(backdrop[$0]) * da * (1 - sa)) / alpha + 0.5) } + [UInt8(alpha * 255.0 + 0.5)]
        }
        let sr = Float(source[0]) / 255.0, sg = Float(source[1]) / 255.0, sb = Float(source[2]) / 255.0
        let br = Float(backdrop[0]) / 255.0, bg = Float(backdrop[1]) / 255.0, bb = Float(backdrop[2]) / 255.0
        func lit(_ b: Float, _ s: Float) -> Float { s <= 0.5 ? 2 * b * s : 1 - 2 * (1 - b) * (1 - s) }
        func dodge(_ b: Float, _ s: Float) -> Float { b == 0 ? 0 : (s == 1 ? 1 : min(1, b / (1 - s))) }
        func burn(_ b: Float, _ s: Float) -> Float { b == 1 ? 1 : (s == 0 ? 0 : 1 - min(1, (1 - b) / s)) }
        func soft(_ b: Float, _ s: Float) -> Float {
            let d = b <= 0.25 ? ((16 * b - 12) * b + 4) * b : b.squareRoot()
            return s <= 0.5 ? b - (1 - 2 * s) * b * (1 - b) : b + (2 * s - 1) * (d - b)
        }
        func div(_ b: Float, _ s: Float) -> Float { b == 0 ? 0 : (b >= s ? 1 : b / s) }
        func lum(_ r: Float, _ g: Float, _ b: Float) -> Float { 0.3 * r + 0.59 * g + 0.11 * b }
        func sat(_ r: Float, _ g: Float, _ b: Float) -> Float { max(r, g, b) - min(r, g, b) }
        func setSat(_ r: Float, _ g: Float, _ b: Float, _ v: Float) -> (Float, Float, Float) {
            let lo = min(r, g, b), hi = max(r, g, b), span = hi - lo
            guard span > 0 else { return (0, 0, 0) }
            return ((r - lo) * v / span, (g - lo) * v / span, (b - lo) * v / span)
        }
        func setLum(_ r: Float, _ g: Float, _ b: Float, _ v: Float) -> (Float, Float, Float) {
            let shift = v - lum(r, g, b)
            var nr = r + shift, ng = g + shift, nb = b + shift
            let lo = min(nr, ng, nb), hi = max(nr, ng, nb)
            if lo < 0, v > lo {
                let k = v / (v - lo)
                nr = v + (nr - v) * k; ng = v + (ng - v) * k; nb = v + (nb - v) * k
            }
            if hi > 1, hi > v {
                let k = (1 - v) / (hi - v)
                nr = v + (nr - v) * k; ng = v + (ng - v) * k; nb = v + (nb - v) * k
            }
            return (nr, ng, nb)
        }
        func sep(_ f: (Float, Float) -> Float) -> (Float, Float, Float) { (f(br, sr), f(bg, sg), f(bb, sb)) }
        let m: (Float, Float, Float)
        switch mode {
        case 1: m = sep { $0 * $1 }
        case 2: m = sep { $0 + $1 - $0 * $1 }
        case 3: m = sep { lit($1, $0) }
        case 4: m = sep(min)
        case 5: m = sep(max)
        case 6: m = sep(dodge)
        case 7: m = sep(burn)
        case 8: m = sep(lit)
        case 9: m = sep(soft)
        case 10: m = sep { abs($0 - $1) }
        case 11: m = sep { $0 + $1 - 2 * $0 * $1 }
        case 12:
            let s = setSat(sr, sg, sb, sat(br, bg, bb))
            m = setLum(s.0, s.1, s.2, lum(br, bg, bb))
        case 13:
            let s = setSat(br, bg, bb, sat(sr, sg, sb))
            m = setLum(s.0, s.1, s.2, lum(br, bg, bb))
        case 14: m = setLum(sr, sg, sb, lum(br, bg, bb))
        case 15: m = setLum(br, bg, bb, lum(sr, sg, sb))
        case 16: m = sep { min(1, $0 + $1) }
        case 17: m = sep { max(0, $0 - $1) }
        case 18: m = sep(div)
        default: m = (sr, sg, sb)
        }
        let sShare = sa * (1 - da) / alpha
        let bShare = sa * da / alpha
        let dShare = da * (1 - sa) / alpha
        func byte(_ own: Float, _ mixed: Float, _ behind: Float) -> UInt8 {
            UInt8(min(1, max(0, own * sShare + mixed * bShare + behind * dShare)) * 255.0 + 0.5)
        }
        return [byte(sr, m.0, br), byte(sg, m.1, bg), byte(sb, m.2, bb), UInt8(alpha * 255.0 + 0.5)]
    }

    func testVectorizedBlendModesMatchScalarReferenceAcrossWidths() throws {
        let side = 7
        var below: [UInt8] = [], above: [UInt8] = []
        let alphas: [UInt8] = [0, 1, 64, 128, 200, 254, 255]
        for y in 0 ..< side {
            for x in 0 ..< side {
                let ba: UInt8 = y < 2 ? 255 : alphas[(x + y) % alphas.count]
                let sa: UInt8 = alphas[(x * 3 + y) % alphas.count]
                below += [UInt8((x * 37 + y * 13) & 0xFF), UInt8((x * 19 + y * 53) & 0xFF), UInt8((x * 71 + y * 29) & 0xFF), ba]
                above += [UInt8((x * 59 + y * 17) & 0xFF), UInt8((x * 41 + y * 83) & 0xFF), UInt8((x * 11 + y * 97) & 0xFF), sa]
            }
        }
        for mode in 0 ... 18 {
            for opacity in [255, 180, 1, 0] {
                let bytes = file(side: side, flags: 1, [
                    layer("below"), layer("above", blend: mode, opacity: opacity),
                    (0x2005, rawCel(layer: 0, width: side, height: side, pixels: below)),
                    (0x2005, rawCel(layer: 1, width: side, height: side, pixels: above)),
                ])
                let blended = try LoomAseprite.parse(bytes).compositedFrames()[0].pixels
                var expected: [UInt8] = []
                for i in stride(from: 0, to: below.count, by: 4) {
                    let dst = below[i + 3] == 0 ? [UInt8]([0, 0, 0, 0]) : Array(below[i ..< i + 4])
                    expected += scalarBlend(Array(above[i ..< i + 4]), over: dst, opacity: Float(opacity) / 255.0, mode: mode)
                }
                XCTAssertEqual(blended, expected, "mode \(mode) opacity \(opacity)")
            }
        }
    }

    func testGrayscaleAndIndexedVectorBlendParity() throws {
        let side = 7
        var gBelow: [UInt8] = [], gAbove: [UInt8] = []
        let alphas: [UInt8] = [0, 1, 90, 180, 255]
        for y in 0 ..< side {
            for x in 0 ..< side {
                gBelow += [UInt8((x * 33 + y * 17) & 0xFF), y < 2 ? 255 : alphas[(x + y) % alphas.count]]
                gAbove += [UInt8((x * 61 + y * 23) & 0xFF), alphas[(x * 2 + y) % alphas.count]]
            }
        }
        for mode in [0, 1, 2, 3, 6, 9, 12, 18] {
            for opacity in [255, 170, 1] {
                let bytes = file(depth: 16, side: side, flags: 1, [
                    layer("below"), layer("above", blend: mode, opacity: opacity),
                    (0x2005, rawCel(layer: 0, width: side, height: side, pixels: gBelow)),
                    (0x2005, rawCel(layer: 1, width: side, height: side, pixels: gAbove)),
                ])
                let blended = try LoomAseprite.parse(bytes).compositedFrames()[0].pixels
                let effectiveMode = (12 ... 15).contains(mode) ? 0 : mode
                var expected: [UInt8] = []
                for i in stride(from: 0, to: gBelow.count, by: 2) {
                    let dst: [UInt8] = gBelow[i + 1] == 0 ? [0, 0, 0, 0] : [gBelow[i], gBelow[i], gBelow[i], gBelow[i + 1]]
                    let src: [UInt8] = [gAbove[i], gAbove[i], gAbove[i], gAbove[i + 1]]
                    expected += scalarBlend(src, over: dst, opacity: Float(opacity) / 255.0, mode: effectiveMode)
                }
                XCTAssertEqual(blended, expected, "gray mode \(mode) opacity \(opacity)")
            }
        }

        let palColors: [[UInt8]] = [
            [0, 0, 0, 0],
            [200, 40, 80, 255],
            [30, 180, 220, 140],
            [250, 210, 10, 255],
            [90, 50, 240, 60],
        ]
        var iBelow: [UInt8] = [], iAbove: [UInt8] = []
        for y in 0 ..< side {
            for x in 0 ..< side {
                iBelow.append(UInt8((x + y) % palColors.count))
                iAbove.append(UInt8((x * 2 + y + 1) % palColors.count))
            }
        }
        for mode in [0, 1, 2, 12, 15] {
            for opacity in [255, 160, 1] {
                let bytes = file(depth: 8, side: side, flags: 1, [
                    palette(first: 0, palColors.map { $0.map(Int.init) }),
                    layer("below"), layer("above", blend: mode, opacity: opacity),
                    (0x2005, rawCel(layer: 0, width: side, height: side, pixels: iBelow)),
                    (0x2005, rawCel(layer: 1, width: side, height: side, pixels: iAbove)),
                ])
                let blended = try LoomAseprite.parse(bytes).compositedFrames()[0].pixels
                var expected: [UInt8] = []
                for i in 0 ..< iBelow.count {
                    let dst = palColors[Int(iBelow[i])]
                    let src = palColors[Int(iAbove[i])]
                    expected += scalarBlend(src, over: dst, opacity: Float(opacity) / 255.0, mode: mode)
                }
                XCTAssertEqual(blended, expected, "indexed mode \(mode) opacity \(opacity)")
            }
        }
    }

    func testDirtyRectClearsStalePixelsAcrossFramesAndGroups() throws {
        let b = AsepriteBuilder()
        b.header(frames: 3, width: 10, height: 10, depth: 32, flags: 3)

        let f0 = AsepriteBuilder()
        f0.chunk(0x2004, layer("base").1)
        f0.chunk(0x2004, layer("grp", group: true, opacity: 200).1)
        f0.chunk(0x2004, layer("child", level: 1).1)
        f0.chunk(0x2005, rawCel(layer: 0, x: 0, y: 0, width: 10, height: 10, pixels: [UInt8](repeating: 255, count: 400)))
        f0.chunk(0x2005, rawCel(layer: 2, x: 1, y: 1, width: 8, height: 8, pixels: (0 ..< 64).flatMap { _ in [UInt8]([10, 20, 30, 255]) }))
        b.bytes += b.frame(f0.bytes, duration: 100, chunkCount: 5)

        let f1 = AsepriteBuilder()
        f1.chunk(0x2005, rawCel(layer: 2, x: 6, y: 6, width: 2, height: 2, pixels: (0 ..< 4).flatMap { _ in [UInt8]([40, 80, 120, 255]) }))
        b.bytes += b.frame(f1.bytes, duration: 100, chunkCount: 1)

        let f2 = AsepriteBuilder()
        b.bytes += b.frame(f2.bytes, duration: 100, chunkCount: 0)

        let frames = try LoomAseprite.parse(b.build()).compositedFrames()
        XCTAssertEqual(frames.count, 3)
        XCTAssertEqual(Array(frames[1].pixels[0 ..< 4]), [0, 0, 0, 0])
        let hit = (6 * 10 + 6) * 4
        XCTAssertEqual(Array(frames[1].pixels[hit ..< hit + 4]), [40, 80, 120, 200])
        XCTAssertEqual(frames[2].pixels, [UInt8](repeating: 0, count: 400))
    }

    func testGroupPictureVectorBlendMatchesScalarReference() throws {
        let side = 7
        var base: [UInt8] = [], child: [UInt8] = []
        for y in 0 ..< side {
            for x in 0 ..< side {
                let ba: UInt8 = y < 2 ? 255 : UInt8((x * 43 + y * 29) & 0xFF)
                let ca: UInt8 = UInt8((x * 53 + y * 17) & 0xFF)
                base += [UInt8((x * 31 + 10) & 0xFF), UInt8((y * 41 + 20) & 0xFF), UInt8((x * 17 + y * 19) & 0xFF), ba]
                child += [UInt8((x * 23 + 90) & 0xFF), UInt8((y * 37 + 50) & 0xFF), UInt8((x * 13 + y * 61) & 0xFF), ca]
            }
        }
        for mode in [0, 1, 9, 12, 14] {
            for opacity in [255, 173, 1, 0] {
                let bytes = file(side: side, flags: 3, [
                    layer("base"),
                    layer("grp", group: true, blend: mode, opacity: opacity),
                    layer("child", level: 1),
                    (0x2005, rawCel(layer: 0, width: side, height: side, pixels: base)),
                    (0x2005, rawCel(layer: 2, width: side, height: side, pixels: child)),
                ])
                let blended = try LoomAseprite.parse(bytes).compositedFrames()[0].pixels
                var expected: [UInt8] = []
                for i in stride(from: 0, to: base.count, by: 4) {
                    let dst = base[i + 3] == 0 ? [UInt8]([0, 0, 0, 0]) : Array(base[i ..< i + 4])
                    let src = child[i + 3] == 0 ? [UInt8]([0, 0, 0, 0]) : Array(child[i ..< i + 4])
                    expected += scalarBlend(src, over: dst, opacity: Float(opacity) / 255.0, mode: mode)
                }
                XCTAssertEqual(blended, expected, "group mode \(mode) opacity \(opacity)")
            }
        }
    }

    func testClippedSpriteSheetCountsOutOfBoundsColours() throws {
        let pixels: [UInt8] = [
            255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255,
            255, 255, 0, 255, 0, 255, 255, 255, 255, 0, 255, 255,
            10, 20, 30, 255, 40, 50, 60, 255, 70, 80, 90, 255,
        ]
        let build = try LoomAseprite.parse(file(side: 3, [
            layer("a"),
            (0x2005, rawCel(layer: 0, width: 3, height: 3, pixels: pixels)),
        ])).makeSpriteSheet(named: "clipped", frameWidth: 2, frameHeight: 2)
        XCTAssertEqual(build.art.width, 2)
        XCTAssertEqual(build.art.height, 2)
        XCTAssertEqual(build.art.palette.count, 10)
        XCTAssertEqual(build.art.indices.count, 4)
        XCTAssertTrue(build.art.indices.allSatisfy { $0 != 0 })
    }
}
