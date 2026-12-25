#if LOOM_CAPTURE && LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import XCTest

final class GlassContentTests: XCTestCase {
    private let size = CGSize(width: 400, height: 300)

    private func screen(_ source: String) throws -> Screen {
        try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
    }

    private func capture(_ screen: Screen, _ steps: [String] = [], scale: Double = 2) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        let ahead = Desktop.ahead
        defer {
            Desktop.ahead = ahead
            try? FileManager.default.removeItem(at: file)
        }
        let options = try Options(["glass.loom", "--scale", String(scale), "--shot", file.path] + steps)
        XCTAssertTrue(try Desktop.run(screen, options))
        return try Data(contentsOf: file)
    }

    private func shot(_ source: String, _ steps: [String] = []) throws -> [UInt8] {
        let screen = try screen(source)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try capture(screen, steps).write(to: file)
        let id = loom_image_open(file.path)
        defer { loom_image_close(id) }
        var bytes = [UInt8](repeating: 0, count: 800 * 600 * 4), read = false
        Desktop.draw = { _ in if !read { read = loom_image_copy(id, &bytes, bytes.count) } }
        defer { Desktop.draw = nil }
        _ = try capture(screen, scale: 1)
        XCTAssertTrue(read)
        return bytes
    }

    private func rgb(_ bytes: [UInt8], _ x: Double, _ y: Double) -> [UInt8] {
        let i = (Int(y * 2) * 800 + Int(x * 2)) * 4
        return [bytes[i + 2], bytes[i + 1], bytes[i]]
    }

    func testContentLensingDrawsTheChildrenRefractedIntoTheGlassAboveThem() throws {
        try XCTSkipUnless(loom_glass_supported())
        func render(_ lensing: Bool) throws -> [UInt8] {
            try shot("""
            ZStack(alignment: .topLeading) {
                Rect().fill("#808080").frame(width: 400, height: 300)
                ZStack(alignment: .topLeading) {
                    Rect().fill("#FF0000").frame(width: 200, height: 20).offset(x: 0, y: 20)
                    Rect().fill("#0000FF").frame(width: 200, height: 6).offset(x: 0, y: 3)
                }.frame(width: 200, height: 150).glass(radius: 12\(lensing ? ", contentLensing: true" : "")).offset(x: 100, y: 75).id("glass")
            }.frame(width: 400, height: 300)
            """)
        }
        let plain = try render(false), lensed = try render(true)
        XCTAssertEqual(rgb(plain, 200, 105)[0], 255)
        XCTAssertGreaterThan(rgb(lensed, 200, 105)[0], 200)
        XCTAssertLessThan(rgb(lensed, 200, 105)[1], 60)
        let different = stride(from: 75.0, through: 90.0, by: 0.5).filter { rgb(plain, 200, $0) != rgb(lensed, 200, $0) }
        XCTAssertGreaterThan(different.count, 4)
        XCTAssertEqual(rgb(lensed, 200, 30), rgb(plain, 200, 30))
    }

    func testAScaledGlassRefractsItsChildrenAtItsSizeAndARoundedParentCutsThem() throws {
        try XCTSkipUnless(loom_glass_supported())
        func bar(_ zoom: Double, _ lensing: Bool) throws -> Double {
            let picture = try shot("""
            ZStack {
                Rect().fill("#808080").frame(width: 400, height: 300)
                ZStack(alignment: .topLeading) {
                    Rect().fill("#FF0000").frame(width: 200, height: 2).offset(y: 6)
                }.frame(width: 200, height: 150).glass(radius: 12, contentLensing: \(lensing)).scale(\(zoom))
            }.frame(width: 400, height: 300)
            """)
            let top = 150 - 75 * zoom
            return try XCTUnwrap(stride(from: 0, through: 12 * zoom, by: 0.5).first { rgb(picture, 200, top + $0)[1] < 60 }) / zoom
        }
        let plain = try bar(1, false), rest = try bar(1, true)
        XCTAssertLessThan(rest, plain - 1)
        for zoom in [0.6, 1.5] { XCTAssertEqual(try bar(zoom, true), rest, accuracy: 0.6 / zoom, "\(zoom)") }

        for zoom in [0.6, 1.5] {
            let card = try shot("""
            ZStack {
                Rect().fill("#808080").frame(width: 400, height: 300)
                ZStack {
                    ZStack { Rect().fill("#FF0000").frame(width: 200, height: 150) }.frame(width: 200, height: 150).glass(radius: 0, contentLensing: true)
                }.frame(width: 200, height: 150).cornerRadius(40).clip().scale(\(zoom))
            }.frame(width: 400, height: 300)
            """)
            for (x, y) in [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)] {
                XCTAssertEqual(rgb(card, 200 + x * 96 * zoom, 150 + y * 71 * zoom), [128, 128, 128], "\(zoom) \(x) \(y)")
            }
            XCTAssertEqual(rgb(card, 200, 150), [255, 0, 0])
        }
    }

    func testForegroundClipsToTheGlassWithItsOwnAlphaAndBelowTheNextSibling() throws {
        try XCTSkipUnless(loom_glass_supported())
        func render(_ content: Bool, _ lensing: Bool) throws -> [UInt8] {
            try shot("""
            ZStack(alignment: .topLeading) {
                Rect().fill("#444444").frame(width: 400, height: 300)
                ZStack(alignment: .topLeading) {
                    if \(content) { Rect().fill("#ff0000").opacity(0.5).frame(width: 240, height: 80).offset(x: -20) }
                }.frame(width: 200, height: 150).glass(radius: 40, contentLensing: \(lensing)).offset(x: 100, y: 75)
                Rect().fill("#0000ff").frame(width: 20, height: 20).offset(x: 190, y: 100)
            }.frame(width: 400, height: 300)
            """)
        }
        let clear = try render(false, false), plain = try render(true, false), lensed = try render(true, true)
        for (x, y) in [(90.0, 120.0), (102, 78)] {
            XCTAssertNotEqual(rgb(plain, x, y), rgb(clear, x, y))
            XCTAssertEqual(rgb(lensed, x, y), rgb(clear, x, y))
        }
        XCTAssertEqual(rgb(lensed, 200, 110), [0, 0, 255])
        XCTAssertEqual(rgb(lensed, 200, 190), rgb(clear, 200, 190))
        for (a, b) in zip(rgb(lensed, 200, 130), rgb(plain, 200, 130)) {
            XCTAssertLessThanOrEqual(abs(Int(a) - Int(b)), 2)
        }
    }

    func testFadingGlassFadesItsTintAndAppliesOpacityToItsChildrenOnce() throws {
        try XCTSkipUnless(loom_glass_supported())
        for lensing in [false, true] {
            for look in ["", ", tint: \"#00FF00\"", ", interactive: true", ", tint: \"#00FF00\", interactive: true"] {
                func render(_ children: Bool, _ opacity: Double) throws -> [UInt8] {
                    try shot("""
                    ZStack(alignment: .topLeading) {
                        Rect().fill("#808080").frame(width: 400, height: 300)
                        ZStack(alignment: .topLeading) {
                            if \(children) { Rect().fill("#FF0000").frame(width: 200, height: 20).offset(x: 0, y: 20) }
                        }.frame(width: 200, height: 150).glass(radius: 12, contentLensing: \(lensing)\(look)).offset(x: 100, y: 75).opacity(\(opacity))
                    }.frame(width: 400, height: 300)
                    """)
                }
                func check(_ picture: [UInt8], _ below: [UInt8], _ above: [UInt8], _ opacity: Double, _ what: String) {
                    for (a, (b, c)) in zip(picture, zip(below, above)) {
                        XCTAssertEqual(Double(a), Double(b) * (1 - opacity) + Double(c) * opacity, accuracy: 3, "\(what), lensing \(lensing)\(look), opacity \(opacity)")
                    }
                }
                let opaque = try rgb(render(false, 1), 200, 105)
                for opacity in [0.01, 0.5] {
                    let glass = try rgb(render(false, opacity), 200, 105)
                    check(glass, [128, 128, 128], opaque, opacity, "glass")
                    check(try rgb(render(true, opacity), 200, 105), glass, [255, 0, 0], opacity, "child")
                }
            }
        }
    }

    func testContinuousChildCornersKeepTheirShapeInsideTheGlass() throws {
        try XCTSkipUnless(loom_glass_supported())
        func render(_ lensing: Bool, curve: String) throws -> [UInt8] {
            try shot("""
            ZStack {
                Rect().fill("#808080").fillWidth().fillHeight()
                ZStack {
                    Rect().fill("#FF0000").frame(width: 140, height: 120).cornerRadius(32, curve: "\(curve)")
                }.frame(width: 260, height: 200).glass(radius: 20, contentLensing: \(lensing))
            }.fillWidth().fillHeight()
            """)
        }
        let plain = try render(false, curve: "continuous")
        let continuous = try render(true, curve: "continuous")
        let circular = try render(true, curve: "circular")
        XCTAssertEqual(rgb(continuous, 269.5, 179), rgb(plain, 269.5, 179))
        XCTAssertLessThan(rgb(continuous, 269.5, 179)[0], rgb(circular, 269.5, 179)[0] - 15)
        XCTAssertGreaterThan(rgb(circular, 269.5, 179)[0], 220)
        XCTAssertLessThan(rgb(circular, 269.5, 179)[1], 60)
    }

    func testGlassContentUpdatesWithoutChangingTheGlass() throws {
        try XCTSkipUnless(loom_glass_supported())
        let source = """
        state on = false
        ZStack {
            ZStack {
                Rect().fill(on ? "#00ff00" : "#ff0000").frame(width: 140, height: 48)
            }.frame(width: 140, height: 48).glass(radius: 24, contentLensing: true).onTap { on = true }
        }.fillWidth().fillHeight()
        """
        let changed = try shot(source, ["--click", "200,150"])
        XCTAssertEqual(rgb(changed, 200, 150), [0, 255, 0])
        XCTAssertNotEqual(rgb(changed, 131, 127), [0, 255, 0])
    }

    func testAnimatedChildrenReuseTheStillFrameAndMoveInsideTheLens() throws {
        try XCTSkipUnless(loom_glass_supported())
        func open(_ x: String) throws -> Screen {
            try screen("""
            state moved = false
            ZStack {
                ZStack(alignment: .topLeading) {
                    Rect().fill("#ff0000").frame(width: 20, height: 60).offset(x: \(x)).animation(duration: 1, curve: "linear")
                }.frame(width: 160, height: 60).glass(radius: 30, contentLensing: true)
            }.fillWidth().fillHeight()
            """)
        }
        let expected = try capture(open("70"))
        let animated = try open("moved ? 120 : 20")
        var time = 0.0
        Desktop.draw = { scale in animated.frame(self.size, scale: scale, time: time) }
        Desktop.pause = { delta in
            time += delta
            if time == 1 { animated.runtime.set("moved", .bool(true)) }
        }
        defer { Desktop.draw = nil; Desktop.pause = nil }
        let middle = try capture(animated, ["--wait", "1", "--wait", "0.5"])
        XCTAssertEqual(middle, expected)
        let renderer = animated.painter.glass
        XCTAssertGreaterThanOrEqual(renderer.contentBuilds, 2)
        XCTAssertGreaterThan(renderer.contentCaptures, renderer.contentBuilds)
    }

    func testTheChildScrollsWithItsGlass() throws {
        try XCTSkipUnless(loom_glass_supported())
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                ZStack {
                    Rect().fill("#ff0000").frame(width: 160, height: 48)
                }.frame(width: 160, height: 48).glass(radius: 24, contentLensing: true).margin(top: 100)
                Rect().frame(width: 10, height: 900)
            }.fillWidth()
        }.frame(width: 400, height: 300)
        """
        let rest = try shot(source), moved = try shot(source, ["--scroll", "200,150,0,-40"])
        XCTAssertEqual(rgb(rest, 200, 124), [255, 0, 0])
        XCTAssertEqual(rgb(moved, 200, 84), [255, 0, 0])
        XCTAssertNotEqual(rgb(moved, 200, 124), [255, 0, 0])
        XCTAssertNotEqual(rgb(moved, 121, 62), [255, 0, 0])
    }

    func testUnsupportedForegroundLeavesTheGlassAndItsChildrenInPlace() throws {
        for child in ["ZStack {}.frame(width: 70, height: 30).glass()", "Rect().fill(.green).frame(width: 80, height: 30).blend(.multiply)"] {
            func render(_ lensing: Bool) throws -> Data {
                try capture(screen("""
                ZStack {
                    ZStack {
                        Rect().fill(.blue).frame(width: 160, height: 60)
                        \(child)
                    }.frame(width: 140, height: 48).glass(radius: 24, contentLensing: \(lensing))
                }.fillWidth().fillHeight()
                """))
            }
            XCTAssertEqual(try render(true), try render(false), child)
        }
    }

    func testDisabledAndFlatGlassNeverCaptureChildren() throws {
        let previous = GlassSetting.requested
        defer { GlassSetting.requested = previous }
        func render(_ lensing: Bool) throws -> Data {
            let document = try screen("""
            ZStack { Text("Foreground") }.frame(width: 200, height: 48).glass(radius: 24, contentLensing: \(lensing))
            """)
            let result = try capture(document, ["--wait", "0.5"])
            XCTAssertEqual(document.painter.glass.contentCaptures, 0)
            XCTAssertEqual(document.painter.glass.contentBuilds, 0)
            return result
        }
        GlassSetting.requested = .gpui
        _ = try render(false)
        GlassSetting.requested = .flat
        XCTAssertEqual(try render(false), try render(true))
    }
}
#endif
