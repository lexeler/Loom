@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class InstanceRecordTests: XCTestCase {
    private let shader = """
    shader halves \"\"\"
    LOOM_INSTANCE(halves) {
        return instance.uv.x < 0.5 && u.targetSize.x == u.size.x * u.scale ? half4(half3(instance.args.rgb), 1) * half(instance.opacity) : half4(0);
    }
    \"\"\"

    """

    private func shot(_ source: String, scale: Int = 1, trust: LoomTrust = .app, state: [String: Value] = [:]) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(source, trust: trust), title: "", size: CGSize(width: 16, height: 16), state: state)
        screen.runtime.trust = trust
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        let id = loom_image_create()
        defer { loom_image_close(id) }
        screen.images.host = { name, _ in
            guard name == "pair" else { return nil }
            let rgba: [UInt8] = [255, 0, 0, 255, 0, 0, 255, 255]
            XCTAssertTrue(loom_image_show(id, 2, 1, rgba, rgba.count))
            return HostPicture(id: id)
        }
        XCTAssertTrue(try Desktop.run(screen, Options(["records.loom", "--scale", "\(scale)", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testCheckedInstancesTurnScaleAndClipTheirLocalCoordinates() throws {
        let source = shader + """
        MetalView("halves", instances: [
            ["x": 8, "y": 8, "width": 8, "height": 4, "rotation": 90, "scale": 1.5, "args": [1, 0, 0]],
            ["x": 2, "y": 16, "width": 8, "height": 6, "args": [0, 0, 1]]
        ]).frame(width: 16, height: 16)
        """
        let reference = ##"""
        ZStack(alignment: .topLeading) {
            Rect().fill("#ff0000").frame(width: 6, height: 6).offset(x: 5, y: 2)
            Rect().fill("#0000ff").frame(width: 2, height: 3).offset(x: 0, y: 13)
        }.frame(width: 16, height: 16)
        """##
        for scale in [1, 2] {
            let expected = try shot(reference, scale: scale)
            for trust in [LoomTrust.untrusted, .user, .app] {
                XCTAssertEqual(try shot(source, scale: scale, trust: trust), expected)
            }
        }
    }

    func testGridCellsSampleTheirOwnRegion() throws {
        let source = """
        MetalView("atlas", instances: [
            ["x": 4, "y": 8, "width": 8, "height": 16, "cell": 1],
            ["x": 12, "y": 8, "width": 8, "height": 16]
        ], textures: [["asset": "pair", "grid": [2, 1], "filter": "nearest"]]).frame(width: 16, height: 16)
        """
        let reference = ##"""
        HStack(spacing: 0) {
            Rect().fill("#0000ff").frame(width: 8, height: 16)
            Rect().fill("#ff0000").frame(width: 8, height: 16)
        }
        """##
        let expected = try shot(reference)
        XCTAssertEqual(try shot(source), expected)
        let tiles = """
        shader tiles \"\"\"
        LOOM_INSTANCE(tiles) {
            if (instance.cellRect.z != 0.5 || instance.cell + instance.index != 1.0) { return half4(0); }
            return inputs.sample0(instance.cellUV) * half(instance.opacity);
        }
        \"\"\"

        """
        XCTAssertEqual(try shot(tiles + source.replacingOccurrences(of: "atlas", with: "tiles")), expected)
    }

    func testInstanceLimitAppliesToRecordsFromState() throws {
        let source = shader + """
        state bars = []
        MetalView("halves", instances: bars).frame(width: 16, height: 16)
        """
        let bar: Value = ["x": 8, "y": 8, "width": 4, "height": 2, "args": [1, 0, 0]]
        let full = Array(repeating: bar, count: LoomShaderCode.maxInstances)
        let extra: [String: Value] = ["bars": .list(full + [bar])]
        let empty = try shot(source)
        let painted = try shot(source, trust: .untrusted, state: ["bars": .list(full)])
        XCTAssertNotEqual(painted, empty)
        XCTAssertEqual(try shot(source, trust: .user, state: extra), empty)
        XCTAssertEqual(try shot(source, state: extra), painted)
    }

    func testAtlasTintAndOpacityBlendInOrder() throws {
        let texture = try XCTUnwrap(InstanceTexture(width: 2, height: 1, bgra: [0, 0, 128, 128, 255, 0, 0, 255], columns: 2, linear: false))
        func picture(_ arguments: [SIMD4<Float>], _ records: [Value]) throws -> [UInt8] {
            let raster = InstanceRaster(width: 2, height: 1, size: CGSize(width: 2, height: 1), fragment: nil, texture: texture, arguments: arguments, time: 0)
            for (i, record) in records.enumerated() {
                let item = try XCTUnwrap(LoomShaderInstanceSpec(record))
                raster.draw(try XCTUnwrap(InstanceQuad(item, values: item.values, index: i, grid: texture.grid)))
            }
            return InstanceRaster.bgra(raster.color)
        }
        let one: Value = ["x": 0.5, "y": 0.5, "width": 1, "height": 1, "cell": 1], both: Value = ["x": 1, "y": 0.5, "width": 2, "height": 1, "opacity": 0.5]
        XCTAssertEqual(try picture([], [one, both]), [191, 0, 64, 255, 0, 0, 64, 64])
        XCTAssertEqual(try picture([SIMD4(0, 1, 0, 0.5)], [both]), [0, 32, 0, 32, 0, 32, 0, 32])
    }

    func testBrightColorsClampBeforeTheNextInstanceBlends() throws {
        let source = """
        shader bright \"\"\"
        LOOM_INSTANCE(bright) { return instance.index == 0.0 ? half4(4, 0, 0, 1) : half4(0, 0, 0, 0.5); }
        \"\"\"
        MetalView("bright", instances: [["x": 8, "y": 8, "width": 16, "height": 16], ["x": 8, "y": 8, "width": 16, "height": 16]]).frame(width: 16, height: 16)
        """
        XCTAssertEqual(try shot(source), try shot(##"Rect().fill("#800000").frame(width: 16, height: 16)"##))
    }

    func testAShaderWithoutItsImageStillDraws() throws {
        let source = """
        shader framed \"\"\"
        LOOM_INSTANCE(framed) { return inputs.sample0(instance.cellUV) + half4(0, 0, 1, 1) * half(instance.cellRect.z); }
        \"\"\"
        MetalView("framed", instances: [["x": 8, "y": 8, "width": 16, "height": 16, "cell": 1]], textures: [["asset": "missing", "grid": [2, 1]]]).frame(width: 16, height: 16)
        """
        XCTAssertEqual(try shot(source), try shot(##"Rect().fill("#0000ff").frame(width: 16, height: 16)"##))
    }

    func testAShaderWithATextureOfAnotherKindReadsItClear() throws {
        for textures in ["[[\"element\": \"title\", \"wrap\": \"zero\"]]", "[[\"noise\": 7, \"width\": 4, \"height\": 4]]", "[[\"asset\": \"pair\", \"wrap\": \"repeat\"], [\"asset\": \"pair\"]]"] {
            let source = """
            shader specks \"\"\"
            LOOM_INSTANCE(specks) { return inputs.sample0(instance.uv) + half4(0, 0, 1, 1); }
            \"\"\"
            MetalView("specks", instances: [["x": 8, "y": 8, "width": 16, "height": 16]], textures: \(textures)).frame(width: 16, height: 16)
            """
            XCTAssertEqual(try shot(source), try shot(##"Rect().fill("#0000ff").frame(width: 16, height: 16)"##), textures)
        }
    }

    func testAListWithAPlaceShaderIsNotDrawnAsRecords() throws {
        let place = """
        shader spot \"\"\"
        LOOM_PLACE(spot) { return float4x4(float4(8, 8, 16, 0), float4(1, 0, 0, 1), float4(0), float4(1, 0, 0, 0)); }
        \"\"\"

        """
        let source = shader + place + """
        state bars = []
        MetalView("halves", instances: bars, place: "spot").frame(width: 16, height: 16)
        """
        let bars: [String: Value] = ["bars": [["x": 8, "y": 8, "width": 16, "height": 16, "args": [1, 0, 0]]]]
        XCTAssertEqual(try shot(source, state: bars), try shot(source))
    }

    func testEveryStillBatchDrawsInOneFrame() throws {
        let (fills, elements) = try batches(12, """
        LOOM_INSTANCE(solid) { return half4(half3(instance.args.rgb), 1); }
        """)
        for e in elements { XCTAssertEqual(try XCTUnwrap(try picture(fills, e, layers: 1)).width, 128) }
    }

    func testOverlappingAndCostlyBatchesLosePixelsBeforeTheyDisappear() throws {
        let (fills, elements) = try batches(3, """
        LOOM_INSTANCE(solid) {
            float sum = 0;
            for (int i = 0; i < 256; i++) { sum += sin(instance.uv.x * float(i)); }
            return half4(half3(instance.args.rgb), sum > 1000.0 ? 0 : 1);
        }
        """)
        let one = try XCTUnwrap(try picture(fills, elements[0], layers: 1)), many = try XCTUnwrap(try picture(fills, elements[1], layers: 40))
        XCTAssertLessThan(one.width, 128)
        XCTAssertLessThan(many.width, one.width)
        for shown in [one, many] {
            XCTAssertEqual(shown.bgra.count, shown.width * shown.width * 4)
            XCTAssertEqual(Array(shown.bgra.prefix(4)), [0, 0, 255, 255])
        }
        XCTAssertLessThan(try XCTUnwrap(try picture(fills, elements[2], layers: 1, moving: true)).width, one.width)
        XCTAssertEqual(try XCTUnwrap(try picture(fills, elements[0], layers: 1)).width, one.width)
    }

    func testManyMovingParticleListsTakeTurnsAndNeverDisappear() throws {
        let (fills, elements) = try batches(5, """
        LOOM_INSTANCE(solid) {
            float sum = 0;
            for (int i = 0; i < 48; i++) { sum += sin(instance.uv.x * float(i)); }
            return half4(half3(instance.args.rgb), sum > 1000.0 ? 0 : 1);
        }
        """)
        let arguments = ShaderArguments([], try Palette(file: nil, name: "Day"))
        func frame(_ turn: Int, lists: Range<Int>) throws -> [Int] {
            var redrawn: [Int] = []
            for list in lists {
                let items = (0 ..< 1000).compactMap { LoomShaderInstanceSpec(["x": .double(Double($0 % 40) * 10 + 5), "y": .double(Double($0 / 40) * 10 + 5), "width": 4, "height": 4, "args": [1, 0, 0]]) }
                let before = fills.computed
                let shown = fills.records("solid", targets: items, positions: items.map(\.values), asset: nil, image: nil, for: elements[list], size: CGSize(width: 400, height: 250),
                                          magnitude: 2, arguments: arguments, time: list < 4 ? Float(turn) : 0, moving: list < 4, turn: turn)
                XCTAssertTrue(try XCTUnwrap(shown.picture, "list \(list) in frame \(turn)").bgra.contains(255))
                if fills.computed > before { redrawn.append(list) }
                XCTAssertEqual(shown.waits, fills.computed == before && list < 4)
            }
            fills.finish(turn: turn - 1)
            return redrawn
        }
        XCTAssertEqual(try frame(1, lists: 0 ..< 5), [0, 1, 2, 3, 4])
        var counts = [Int](repeating: 0, count: 5)
        for turn in 2 ... 41 { for list in try frame(turn, lists: 0 ..< 5) { counts[list] += 1 } }
        XCTAssertEqual(counts[4], 0)
        XCTAssertLessThan(counts[0], 40)
        XCTAssertLessThanOrEqual(try XCTUnwrap(counts[..<4].max()) - (try XCTUnwrap(counts[..<4].min())), 1)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(counts[..<4].min()), 8)
        for turn in 42 ... 44 { _ = try frame(turn, lists: 0 ..< 1) }
        XCTAssertEqual(try frame(45, lists: 0 ..< 1), [0])
    }

    func testListsWithChangingTexturesTakeTurnsAndNeverDisappear() throws {
        let side = 1024, count = 5
        let (fills, elements) = try batches(count, "LOOM_INSTANCE(solid) { return half4(1); }")
        let arguments = ShaderArguments([], try Palette(file: nil, name: "Day")), asset = try XCTUnwrap(InstanceAsset(["asset": "pair"]))
        let items = [try XCTUnwrap(LoomShaderInstanceSpec(["x": 4, "y": 4, "width": 8, "height": 8]))]
        let ids = elements.map { _ in loom_image_create() }
        defer { ids.forEach(loom_image_close) }
        for moving in [true, false] {
            var seen = [Int](repeating: 0, count: count)
            for frame in 1 ... 24 {
                let turn = moving ? frame : 24 + frame
                for list in 0 ..< count {
                    let rgba = [UInt8](repeating: UInt8(turn), count: side * side * 4)
                    XCTAssertTrue(loom_image_show(ids[list], UInt32(side), UInt32(side), rgba, rgba.count))
                    let shown = fills.records("atlas", targets: items, positions: items.map(\.values), asset: asset, image: InstanceImage(ids[list]), for: elements[list],
                                              size: CGSize(width: 8, height: 8), magnitude: 1, arguments: arguments, time: 0, moving: moving, turn: turn)
                    guard let picture = shown.picture else {
                        XCTAssertTrue(shown.waits)
                        XCTAssertEqual(turn, 1, "list \(list) is empty in frame \(turn), moving \(moving)")
                        continue
                    }
                    let drawn = Int(picture.bgra[(4 * 8 + 4) * 4 + 3])
                    XCTAssertEqual(shown.waits, drawn != turn)
                    XCTAssertLessThanOrEqual(turn - drawn, 2, "list \(list), moving \(moving)")
                    if drawn == turn { seen[list] += 1 }
                }
                fills.finish(turn: turn - 1)
            }
            XCTAssertLessThanOrEqual(try XCTUnwrap(seen.max()) - (try XCTUnwrap(seen.min())), 1)
        }
    }

    func testAShaderTooCostlyForOnePixelIsNotDrawn() throws {
        let (fills, elements) = try batches(1, """
        float wave(float x) {
            float sum = 0;
            for (int i = 0; i < 1024; i++) { for (int j = 0; j < 64; j++) { sum += sin(x * float(i + j)); } }
            return sum;
        }
        LOOM_INSTANCE(solid) {
            float sum = 0;
            for (int i = 0; i < 1024; i++) { sum += wave(float(i)); }
            return half4(sum);
        }
        """)
        XCTAssertNil(try picture(fills, elements[0], layers: 1))
        XCTAssertEqual(fills.computed, 0)
    }

    private func batches(_ count: Int, _ code: String) throws -> (PortableFills, [Element]) {
        let source = "shader solid \"\"\"\n" + code + "\n\"\"\"\nVStack { for i in range(\(count)) key i { Rect().frame(width: 8, height: 8) } }"
        let palette = try Palette(file: nil, name: "Day"), images = try Images(icons: nil, media: nil)
        let session = LoomLayoutSession(document: try LoomCompiler.compile(source, trust: .untrusted), measurer: Typesetter(palette: palette, images: images))
        _ = session.layout(in: CGSize(width: 100, height: 400))
        var elements: [Element] = []
        try XCTUnwrap(session.runtime.root).forEachDescendant { if $0.kind == .rect { elements.append($0) } }
        XCTAssertEqual(elements.count, count)
        return (PortableFills(session.runtime.document), elements)
    }

    private func picture(_ fills: PortableFills, _ e: Element, layers: Int, moving: Bool = false) throws -> (bgra: [UInt8], width: Int)? {
        let arguments = ShaderArguments([], try Palette(file: nil, name: "Day"))
        let record: Value = ["x": 64, "y": 64, "width": 128, "height": 128, "args": [1, 0, 0]]
        let items = Array(repeating: record, count: layers).compactMap { LoomShaderInstanceSpec($0) }
        return fills.records("solid", targets: items, positions: items.map(\.values), asset: nil, image: nil, for: e, size: CGSize(width: 128, height: 128),
                             magnitude: 1, arguments: arguments, time: 0, moving: moving, turn: 1).picture
    }

    func testTextureSamplingClampsAtTheEdgesAndRejectsOversizeInputs() throws {
        let texture = try XCTUnwrap(InstanceTexture(width: 2, height: 1, bgra: [0, 0, 255, 255, 255, 0, 0, 255]))
        XCTAssertEqual(texture.sample(SIMD2(0.5, 0)), SIMD4(0.5, 0, 0.5, 1))
        XCTAssertEqual(texture.sample(SIMD2(-10, 5)), SIMD4(1, 0, 0, 1))
        XCTAssertEqual(texture.sample(SIMD2(.nan, 0)), .zero)
        XCTAssertFalse(InstanceTexture.accepts(width: Int.max, height: 1))
        XCTAssertFalse(InstanceTexture.accepts(width: 1024, height: 1025))
        XCTAssertNil(InstanceAsset(["asset": "pair", "grid": [2, 0]]))
        XCTAssertNil(InstanceAsset(["asset": "pair", "filter": "trilinear"]))
    }
}
