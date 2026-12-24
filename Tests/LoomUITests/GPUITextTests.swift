#if DEBUG && os(macOS)
import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI

private final class ScaledWindow: NSWindow {
    var density: CGFloat = 2
    override var backingScaleFactor: CGFloat { density }
}

final class GPUITextTests: XCTestCase {
    private static let bridge: ValueTransformer? = {
        guard let path = ProcessInfo.processInfo.environment["LOOM_GPUI_BUNDLE"],
              let type = Bundle(path: path)?.principalClass as? ValueTransformer.Type else { return nil }
        return type.init()
    }()

    private let size = CGSize(width: 420, height: 520)
    private var windows: [NSWindow] = []

    override func tearDown() {
        GPUIText.enabled = false
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private static let samples = """
    VStack(spacing: 3, alignment: .leading) {
        Text("The quick brown fox, AVATAR fjord — 1234").font(size: 11)
        Text("Привет, мир! Съешь ещё этих булочек").font(size: 13).color(.accent)
        Text("שלום עולם مرحبا بالعالم mixed").font(size: 14)
        Text("Semibold and wide").font(size: 15, weight: .semibold).color(.secondary)
        Text("Monospaced 0O1lI|").font(size: 12.5).monospaced()
        Text("A longer paragraph that wraps over several lines so every line gets its own baseline and origin in the bitmap.").font(size: 13).color(.secondary).frame(width: 260)
        Text("Faded text overlapping itself").font(size: 16).opacity(0.4)
        Text("Centered").font(size: 13).textAlign(.center).frame(width: 311)
        Text("Trailing").font(size: 13).textAlign(.trailing).frame(width: 311.5)
        Text("Large").font(size: 41, weight: .bold).color(.accent)
        Text("**Bold**, *italic* and [a link](https://t.me)").font(size: 13).markdown()
        Text("Emoji 😀 in 👍🏽 text ❤️ here").font(size: 15)
        Text("Smaller 😀🎉 ones").font(size: 11).color(.secondary).opacity(0.6)
        Text("Inline `code span` and more").font(size: 13).markdown(.rich)
        Text("```\\nlet a = 1\\nprint(a, a + 1)\\n```").font(size: 13).markdown(.rich)
        Text("Fading `code span` here").font(size: 13).markdown(.rich).opacity(0.5)
        Text("Smoothed text").font(size: 13).smoothFonts()
        Text("Kerned text").font(size: 11.5).kerning(0.92)
        HStack(spacing: 12) {
            Text("Turned").font(size: 14).rotation(8)
            Text("Clipped by a round box").font(size: 14).frame(width: 90, height: 14).background(.surface).cornerRadius(7).clip()
            VStack { Text("Group").font(size: 13); Text("faded").font(size: 13) }.opacity(0.5)
        }
    }.padding(7.5)
    """

    private func makeView(_ source: String, theme: LoomTheme, density: CGFloat) throws -> LoomView {
        let view = LoomView(document: try Document(data: try LoomCompiler.compile(source).encoded()), frame: NSRect(origin: .zero, size: size))
        view.theme = theme
        let window = ScaledWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        window.density = density
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        TextRasterizer.shared.waitForPending()
        return view
    }

    private func texts(_ view: LoomView) -> [TextLayer] {
        var found: [TextLayer] = []
        view.runtime.root.forEachDescendant { if let layer = $0.renderObject as? TextLayer { found.append(layer) } }
        return found
    }

    private func render(_ view: LoomView, _ density: CGFloat, mirror: GPUIMirror = GPUIMirror()) throws -> [UInt8] {
        guard let bridge = Self.bridge else { throw XCTSkip("set LOOM_GPUI_BUNDLE to the bundle built by Devkit/gpui/build.sh") }
        let root = try XCTUnwrap(view.layer)
        let frame = mirror.frame(root: root, size: size, scale: density, time: 1)
        let request: [Any] = ["render", Int(size.width * density), Int(size.height * density), Double(density), frame.data]
        return [UInt8](try XCTUnwrap(bridge.transformedValue(request) as? Data))
    }

    private func save(_ pixels: [UInt8], _ density: CGFloat, _ name: String) {
        let width = Int(size.width * density), height = Int(size.height * density)
        guard let folder = ProcessInfo.processInfo.environment["LOOM_GPUI_SHOTS"], let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: LoomRasterSpace.sRGB,
                                  bitmapInfo: CGBitmapInfo(rawValue: LoomBitmap.bgra), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    func testGlyphRunsFollowCoreTextOrderWithoutRenderer() {
        let text = NSMutableAttributedString(string: "abcאב", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        text.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 18), range: NSRange(location: 0, length: 3))
        for sample: NSAttributedString in [NSAttributedString(string: ""), text] {
            let line = CTLineCreateWithAttributedString(sample)
            let native = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
            let expected = native.map { CTRunGetGlyphCount($0) }.filter { $0 > 0 }
            if sample.length > 0 { XCTAssertGreaterThan(expected.count, 1) }
            let runs = GPUIGlyphRun.runs(in: line)
            XCTAssertEqual(runs.map(\.count), expected)
            XCTAssertEqual(runs.map(\.count), expected)
        }
    }

    func testGlyphsMatchTheRasterDayAndNightAtBothScales() throws {
        for density in [1, 2] as [CGFloat] {
            for (name, theme) in [("day", LoomTheme.light), ("night", LoomTheme.dark)] {
                GPUIText.enabled = false
                let raster = try render(try makeView(Self.samples, theme: theme, density: density), density)
                GPUIText.enabled = true
                let view = try makeView(Self.samples, theme: theme, density: density)
                XCTAssertGreaterThanOrEqual(texts(view).filter { $0.gpuiText != nil }.count, 10, "\(GPUIText.refused)")
                let glyphs = try render(view, density)
                save(raster, density, "text-\(name)-\(Int(density))x-raster")
                save(glyphs, density, "text-\(name)-\(Int(density))x-glyphs")
                var worst = 0, over = 0, inked = 0
                for index in raster.indices {
                    let difference = abs(Int(raster[index]) - Int(glyphs[index]))
                    worst = max(worst, difference)
                    if difference > 3 { over += 1 }
                    if raster[index] != raster[index % 4] { inked += 1 }
                }
                print("MEASURE text \(name) \(density)x: worst \(worst), over 3 levels \(over) of \(inked)")
                XCTAssertGreaterThan(inked, 5000)
                XCTAssertLessThanOrEqual(worst, 3, "\(name) \(density)x")
            }
        }
    }

    func testScaledTextKeepsItsCoverageOnADarkBackground() throws {
        func pixels(_ glyphs: Bool, _ ink: String, _ paper: String) throws -> [UInt8] {
            GPUIText.enabled = glyphs
            return try render(try makeView("VStack { Text(\"Scaled text\").font(size: 14).color(\"\(ink)\").scale(1.3) }.frame(width: 420, height: 520).background(\"\(paper)\")", theme: .light, density: 2), 2)
        }
        func worst(_ light: [UInt8], _ dark: [UInt8]) -> Int {
            light.indices.reduce(0) { $1 % 4 == 3 ? $0 : max($0, abs(Int(light[$1]) + Int(dark[$1]) - 255)) }
        }
        let light = try pixels(true, "#000000", "#FFFFFF"), dark = try pixels(true, "#FFFFFF", "#000000")
        let rasterLight = try pixels(false, "#000000", "#FFFFFF"), rasterDark = try pixels(false, "#FFFFFF", "#000000")
        let same = zip(light, rasterLight).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
        print("MEASURE scaled text: glyphs \(worst(light, dark)), raster \(worst(rasterLight, rasterDark)), black on white \(same)")
        XCTAssertTrue(light.contains { $0 < 40 })
        XCTAssertLessThanOrEqual(worst(light, dark), 2)
        XCTAssertLessThanOrEqual(same, 3)
    }

    func testASnapshotStillShowsTheText() throws {
        GPUIText.enabled = false
        let expected = try XCTUnwrap(try makeView(Self.samples, theme: .light, density: 2).snapshotImage(scale: 2)?.dataProvider?.data as Data?)
        GPUIText.enabled = true
        let view = try makeView(Self.samples, theme: .light, density: 2)
        XCTAssertEqual(try XCTUnwrap(view.snapshotImage(scale: 2)?.dataProvider?.data as Data?), expected)
        for layer in texts(view) where layer.gpuiText != nil { XCTAssertNil(layer.contents) }
    }

    func testEqualGlyphsAreRegisteredOnceAndReleasedWithTheirText() throws {
        GPUIText.enabled = true
        let view = try makeView("VStack { Text(\"aaaaaaaa\").font(size: 13).monospaced(); Text(\"aaaa\").font(size: 13).monospaced() }", theme: .light, density: 2)
        let mirror = GPUIMirror()
        let root = try XCTUnwrap(view.layer)
        let first = mirror.frame(root: root, size: size, scale: 2, time: 1)
        XCTAssertEqual(mirror.resources.textCount, 2)
        XCTAssertLessThanOrEqual(mirror.resources.glyphCount, 4)
        XCTAssertEqual(mirror.resources.imageCount, 0)
        let second = mirror.frame(root: root, size: size, scale: 2, time: 2)
        XCTAssertLessThan(second.data.count, first.data.count)
        for time in 3 ... 6 { _ = mirror.frame(root: CALayer(), size: size, scale: 2, time: Double(time)) }
        XCTAssertEqual(mirror.resources.textCount, 0)
    }

    func testOffscreenTextThatReachesIntoViewIsDrawn() throws {
        GPUIText.enabled = true
        for gravity in [CALayerContentsGravity.center, .resize] {
            let view = try makeView("VStack { Text(\"Reaches into view\").font(size: 13) }", theme: .light, density: 2)
            let shown = try XCTUnwrap(texts(view).first)
            XCTAssertNotNil(shown.gpuiText)
            let root = CALayer(), row = LoomLayer(), mirror = GPUIMirror()
            root.isGeometryFlipped = true
            root.frame = CGRect(origin: .zero, size: size)
            row.frame = CGRect(x: 0, y: size.height + 40, width: size.width, height: 40)
            root.addSublayer(row)
            row.addSublayer(shown)
            shown.contentsGravity = gravity
            shown.frame = CGRect(x: 10, y: 0, width: 100, height: 20)
            for time in 1 ... 2 { _ = mirror.frame(root: root, size: size, scale: 2, time: Double(time)) }
            XCTAssertEqual(mirror.resources.textCount, 0)
            shown.contentsScale = 0.1
            _ = mirror.frame(root: root, size: size, scale: 2, time: 3)
            XCTAssertEqual(mirror.resources.textCount, 1, gravity.rawValue)
        }
    }

    func testATextIsFreedWithItsLayer() throws {
        GPUIText.enabled = true
        weak var text: GPUIText?
        try autoreleasepool {
            let view = try makeView("VStack { Text(\"Freed with its layer\").font(size: 13) }", theme: .light, density: 2)
            let shown = try XCTUnwrap(texts(view).first)
            text = shown.gpuiText
            XCTAssertNotNil(text)
            shown.image = nil
            XCTAssertNil(shown.gpuiText)
        }
        XCTAssertNil(text)
    }

    func testUnderlinedTextKeepsItsPicture() throws {
        GPUIText.enabled = true
        let view = try makeView("VStack { Text(\"Underlined\").font(size: 13).underline() }", theme: .light, density: 2)
        let layer = try XCTUnwrap(texts(view).first)
        XCTAssertNil(layer.gpuiText)
        XCTAssertTrue(layer.hasGlyphs)
    }

    private func renderText(_ box: TextBox, color: CGColor = LoomTheme.rgb(0x29354A), scale: CGFloat = 2,
                            inset: Insets = Insets(), space: CGColorSpace = LoomRasterSpace.sRGB, reusing previous: GPUIText? = nil) throws -> GPUIText {
        let size = CGSize(width: 320, height: box.size.height + inset.vertical)
        let key = TextRasterizer.key(box, color, size, scale, inset, .start, space)
        let plan = TextRasterizer.Plan(key: key, size: size, inset: inset, align: .start, mode: 0)
        return try XCTUnwrap(GPUIText.make(box, color: color, plan: plan, scale: scale, reusing: previous))
    }

    private func assertSameGlyphs(_ actual: GPUIText, _ expected: GPUIText, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(expected.spots.isEmpty, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, file: file, line: line)
        XCTAssertEqual(actual.layered, expected.layered, file: file, line: line)
        XCTAssertEqual(actual.spots.count, expected.spots.count, file: file, line: line)
        let mismatch = zip(actual.spots, expected.spots).enumerated().first {
            let (a, b) = $0.element
            return a.x != b.x || a.y != b.y || a.color != b.color
                || a.glyph.width != b.glyph.width || a.glyph.height != b.glyph.height
                || a.glyph.colored != b.glyph.colored || a.glyph.pixels != b.glyph.pixels
        }
        XCTAssertNil(mismatch?.offset, file: file, line: line)
    }

    func testColorGlyphsFollowTheRasterProfileWhenMovingBetweenDisplays() throws {
        let system = TextSystem(theme: .light)
        let key = TextKey(text: "A  😀", font: FontSpec(size: 15), lineLimit: 1, align: .start, strike: false, underline: false)
        let box = try XCTUnwrap(system.box(for: key, width: 320))
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let rgb = LoomRasterSpace.sRGB
        for scale: CGFloat in [1, 2] {
            var previous: GPUIText?
            for space in [rgb, p3, rgb] {
                let text = try renderText(box, scale: scale, space: space, reusing: previous)
                let emoji = try XCTUnwrap(text.spots.first { $0.glyph.colored })
                let glyph = emoji.glyph
                let reference = try XCTUnwrap(text.picture)
                let context = try XCTUnwrap(LoomRasterSpace.context(width: glyph.width, height: glyph.height))
                context.setBlendMode(.copy)
                context.interpolationQuality = .none
                context.draw(reference, in: CGRect(x: -emoji.x, y: emoji.y + glyph.height - text.height, width: text.width, height: text.height))
                let bytes = try XCTUnwrap(context.makeImage()?.dataProvider?.data as Data?)
                var worst = 0
                for y in 0 ..< glyph.height {
                    for x in 0 ..< glyph.width * 4 {
                        worst = max(worst, abs(Int(bytes[y * context.bytesPerRow + x]) - Int(glyph.pixels[y * glyph.width * 4 + x])))
                    }
                }
                XCTAssertLessThanOrEqual(worst, 3, "\(space) at \(scale)x")
                previous = text
            }
        }
    }

    func testFlatTextReusesCoverageButNotColorGlyphsAcrossDisplays() throws {
        let key = TextKey(text: "A  😀", font: FontSpec(size: 15), lineLimit: 1, align: .start, strike: false, underline: false)
        let box = try XCTUnwrap(TextSystem(theme: .light).box(for: key, width: 320))
        let size = CGSize(width: 320, height: box.size.height)
        let op = DrawOp.text(CGRect(origin: .zero, size: size), box, LoomTheme.rgb(0x29354A), Insets(), .start)
        func flat(_ space: CGColorSpace) throws -> GPUIText {
            let scene = GPUIFlatScene([op], size: size, scale: 2, space: space)
            return try XCTUnwrap(scene.parts.compactMap { part -> GPUIText? in
                guard case let .text(text, _) = part else { return nil }
                return text
            }.first)
        }
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let first = try flat(LoomRasterSpace.sRGB)
        let second = try flat(p3)
        let back = try flat(LoomRasterSpace.sRGB)
        let letter = try XCTUnwrap(first.glyphs.first { !$0.colored })
        let emoji = try XCTUnwrap(first.glyphs.first { $0.colored })
        XCTAssertTrue(second.glyphs.contains { $0 === letter })
        XCTAssertFalse(second.glyphs.contains { $0 === emoji })
        XCTAssertTrue(back.glyphs.contains { $0 === emoji })
        assertSameGlyphs(first, back)
    }

    func testAHighlightPlacesTheGlyphsOfATextShapedWithItsColours() throws {
        let warm = TextSystem(theme: .light), cold = TextSystem(theme: .light)
        warm.sharedBoxes = LoomSharedTextBoxes(limit: 64)
        cold.sharedBoxes = nil
        let text = "Bring AVATAR photos to the office near the station عندما نلتقي 🎉 tomorrow, because everyone asked"
        for word in ["AVA", "photos", "station", "tomorrow, because everyone", "Bring", "asked"] {
            let range = try XCTUnwrap(text.range(of: word))
            for limit in [0, 1, 2] {
                var key = TextKey(text: "", font: FontSpec(size: 14), lineLimit: limit, align: .start, strike: false, underline: false, ink: .token("secondary"))
                key.spans = .list([
                    .record(["text": .string(String(text[..<range.lowerBound]))]),
                    .record(["text": .string(word), "color": "accent", "background": "accent@0.15", "backgroundPadding": 0]),
                    .record(["text": .string(String(text[range.upperBound...]))]),
                ])
                let highlighted = try XCTUnwrap(warm.box(for: key, width: 190)), shaped = try XCTUnwrap(cold.layout(key, width: 190, generation: nil))
                XCTAssertFalse(highlighted.inkRanges.isEmpty)
                XCTAssertTrue(shaped.inkRanges.isEmpty)
                assertSameGlyphs(try renderText(highlighted), try renderText(shaped))
            }
        }
    }

    private func highlight(_ word: Range<Int>, in text: String, size: Double = 14, limit: Int = 0, ink: String = "accent") -> TextKey {
        let source = text as NSString
        var key = TextKey(text: "", font: FontSpec(size: size), lineLimit: limit, align: .start, strike: false, underline: false, ink: .token("secondary"))
        key.spans = .list([
            .record(["text": .string(source.substring(to: word.lowerBound))]),
            .record(["text": .string(source.substring(with: NSRange(word))), "color": .string(ink), "background": "accent@0.15", "backgroundPadding": 0]),
            .record(["text": .string(source.substring(from: word.upperBound))]),
        ])
        return key
    }

    func testHighlightFollowsTheProfileOfTheDisplay() throws {
        let warm = TextSystem(theme: .light), cold = TextSystem(theme: .light)
        warm.sharedBoxes = LoomSharedTextBoxes(limit: 16)
        cold.sharedBoxes = nil
        let key = highlight(0 ..< 4, in: "Meet 😀 after work")
        let box = try XCTUnwrap(warm.box(for: key, width: 320))
        let plain = try XCTUnwrap(box.highlightBase)
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        for space in [LoomRasterSpace.sRGB, p3, LoomRasterSpace.sRGB] {
            let actual = try renderText(box, space: space)
            XCTAssertNotNil(plain.gpuiPlainSpots)
            XCTAssertTrue(actual.spots.contains { $0.glyph.colored })
            let fresh = try XCTUnwrap(cold.layout(key, width: 320, generation: nil))
            assertSameGlyphs(actual, try renderText(fresh, space: space))
        }
    }

    func testHighlightsCopyThePlacedGlyphsOfTheirText() throws {
        let text = "Meet at the station, then the office שלום 🎉 and the river bank before the last train leaves"
        let words = ["Meet", "station", "office", "river bank", "leaves"].map { Range((text as NSString).range(of: $0))! }
        for theme in [LoomTheme.light, .dark] {
            let warm = TextSystem(theme: theme), cold = TextSystem(theme: theme)
            warm.sharedBoxes = LoomSharedTextBoxes(limit: 64)
            cold.sharedBoxes = nil
            for (size, width, limit) in [(14.0, CGFloat(190), 0), (14, 190, 2), (14, 150, 0), (17, 190, 0)] {
                var plain: TextBox?
                for (index, word) in words.enumerated() {
                    let key = highlight(word, in: text, size: size, limit: limit)
                    let box = try XCTUnwrap(warm.box(for: key, width: width)), fresh = try XCTUnwrap(cold.layout(key, width: width, generation: nil))
                    let base = try XCTUnwrap(box.highlightBase)
                    if index == 0 { XCTAssertNil(base.gpuiPlainSpots) } else { XCTAssertTrue(base === plain) }
                    plain = base
                    for (scale, inset) in [(2, Insets()), (1, Insets()), (2, Insets(top: 0.3, leading: 0.7)), (2, Insets(bottom: 0.25))] as [(CGFloat, Insets)] {
                        let expected = try renderText(fresh, scale: scale, inset: inset), before = GPUIText.copiedSpots
                        let actual = try renderText(box, scale: scale, inset: inset)
                        assertSameGlyphs(actual, expected)
                        XCTAssertGreaterThan(GPUIText.copiedSpots - before, 40)
                    }
                }
            }
        }
    }

    func testAHighlightThatCutsJoinedGlyphsPlacesOnlyThatPartAgain() throws {
        let warm = TextSystem(theme: .light), cold = TextSystem(theme: .light)
        warm.sharedBoxes = LoomSharedTextBoxes(limit: 256)
        cold.sharedBoxes = nil
        let text = "каждый file__name #tag"
        var cuts = 0
        for scale in [1, 2] as [CGFloat] {
            for start in 0 ..< text.utf16.count {
                for end in [start + 1, start + 3] where end <= text.utf16.count {
                    let key = highlight(start ..< end, in: text)
                    let box = try XCTUnwrap(warm.box(for: key, width: 300)), fresh = try XCTUnwrap(cold.layout(key, width: 300, generation: nil))
                    XCTAssertNotNil(box.highlightBase)
                    let expected = try renderText(fresh, scale: scale), before = GPUIText.copiedSpots
                    let actual = try renderText(box, scale: scale)
                    assertSameGlyphs(actual, expected)
                    let copied = GPUIText.copiedSpots - before
                    if copied > 0, copied < actual.spots.count - 1 { cuts += 1 }
                }
            }
        }
        XCTAssertGreaterThan(cuts, 0)
    }

    func testAHighlightDrawsWithoutItsText() throws {
        let text = "Meet at the station", word = 12 ..< 19
        let cold = TextSystem(theme: .light)
        cold.sharedBoxes = nil
        var box: TextBox?
        try autoreleasepool {
            let warm = TextSystem(theme: .light)
            warm.sharedBoxes = LoomSharedTextBoxes(limit: 8)
            box = try XCTUnwrap(warm.box(for: highlight(word, in: text), width: 190))
            XCTAssertNotNil(box?.highlightBase)
        }
        let highlighted = try XCTUnwrap(box), before = GPUIText.copiedSpots
        XCTAssertNil(highlighted.highlightBase)
        let fresh = try XCTUnwrap(cold.layout(highlight(word, in: text), width: 190, generation: nil))
        assertSameGlyphs(try renderText(highlighted), try renderText(fresh))
        XCTAssertEqual(GPUIText.copiedSpots, before)
    }

    func testASmoothedHighlightPlacesItsOwnGlyphs() throws {
        let warm = TextSystem(theme: .light), cold = TextSystem(theme: .light)
        warm.sharedBoxes = LoomSharedTextBoxes(limit: 8)
        cold.sharedBoxes = nil
        var key = highlight(12 ..< 19, in: "Meet at the station")
        key.smooth = true
        let box = try XCTUnwrap(warm.box(for: key, width: 190)), before = GPUIText.copiedSpots
        XCTAssertNotNil(box.highlightBase)
        assertSameGlyphs(try renderText(box), try renderText(try XCTUnwrap(cold.layout(key, width: 190, generation: nil))))
        XCTAssertEqual(GPUIText.copiedSpots, before)
    }

    func testJoiningOverlappingGlyphsKeepsOtherRunsAndSkipsSpaces() throws {
        let font = try XCTUnwrap(NSFont(name: "Menlo", size: 16))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .kern: -2.0, .init(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let lines = ["A", "███   ██    i", "😀"].map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: attributes)) }
        let key = TextKey(text: "", font: FontSpec(size: 16), lineLimit: 0, align: .start, strike: false, underline: false)
        for scale in [1, 2] as [CGFloat] {
            func spots(_ rows: Range<Int>) throws -> [GPUIText.Spot] {
                let origins = rows.map { CGPoint(x: 2.5, y: CGFloat(26 + 32 * $0)) }
                let box = TextBox(key: key, width: 320, lines: Array(lines[rows]), origins: origins, size: CGSize(width: 320, height: 104))
                return try renderText(box, scale: scale).spots
            }
            let all = try spots(0..<3)
            let middle = try spots(1..<2)
            XCTAssertEqual(middle.count, 3)
            let separate = try spots(0..<1) + middle + spots(2..<3)
            XCTAssertEqual(all.count, separate.count)
            XCTAssertTrue(all.last?.glyph.colored == true)
            for (combined, single) in zip(all, separate) {
                XCTAssertEqual(combined.x, single.x)
                XCTAssertEqual(combined.y, single.y)
                XCTAssertEqual(combined.glyph.pixels, single.glyph.pixels)
            }
        }
    }

    func testAppendedSpansReusePlacedLinesAndMatchFreshGlyphs() throws {
        let incremental = TextSystem(theme: .light)
        incremental.sharedBoxes = nil
        let initialSpans: [Value] = (0..<32).map { index in
            .record(["text": .string("Part \(index) keeps AVATAR, office, café and vivid words in order. "), "bold": .bool(index.isMultiple(of: 3))])
        }
        var key = TextKey(text: "", font: FontSpec(size: 14), lineLimit: 0, align: .start, strike: false, underline: false)
        var spans = initialSpans + [.record(["text": .string("tail")])]
        var previous: GPUIText?
        var previousBox: TextBox?
        let growth = String(repeating: " another complete set of fresh words", count: 15)
        for token in ["", " a", " b", " c", growth] {
            if !token.isEmpty { spans.append(.record(["text": .string(token)])) }
            key.spans = .list(spans)
            let box = try XCTUnwrap(incremental.layout(key, width: 290, generation: nil))
            let cold = TextSystem(theme: .light)
            cold.sharedBoxes = nil
            let freshBox = try XCTUnwrap(cold.layout(key, width: 290, generation: nil))
            XCTAssertFalse(box === freshBox)
            XCTAssertGreaterThan(box.lines.count, 16)
            let reusedBefore = GPUIText.reusedLines
            let actual = try renderText(box, reusing: previous)
            if let previousBox {
                XCTAssertTrue(box.lines.first === previousBox.lines.first)
                if token == growth { XCTAssertGreaterThan(box.size.height, previousBox.size.height) }
                XCTAssertGreaterThan(GPUIText.reusedLines - reusedBefore, 16)
            }
            let reusedAfter = GPUIText.reusedLines
            let expected = try renderText(freshBox)
            XCTAssertEqual(GPUIText.reusedLines, reusedAfter)
            assertSameGlyphs(actual, expected)
            previous = actual
            previousBox = box
        }
    }

    func testPlacedLinesMatchFreshGlyphsWhenDisplayContextChanges() throws {
        let key = TextKey(text: "", font: FontSpec(size: 14), lineLimit: 0, align: .start, strike: false, underline: false)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14),
            .init(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        let lines = (0..<24).map { index in
            CTLineCreateWithAttributedString(NSAttributedString(string: index == 18 ? "Emoji 😀 changes position" : "Line \(index) office", attributes: attributes))
        }
        let origins = lines.indices.map { CGPoint(x: 0, y: 14 + 18 * $0) }
        let size = CGSize(width: 290, height: 24 * 18)
        let box = TextBox(key: key, width: 290, lines: lines, origins: origins, size: size)
        box.canReuseWrappedLines = true
        let previous = try renderText(box)
        XCTAssertTrue(previous.spots.contains { $0.glyph.colored })
        let cases: [(CGColor, CGFloat, Insets)] = [
            (LoomTheme.rgb(0xAD2031), 2, Insets()),
            (LoomTheme.rgb(0x29354A), 1, Insets()),
            (LoomTheme.rgb(0x29354A), 2, Insets(top: 0.75, leading: 1.25)),
        ]
        for (color, scale, inset) in cases {
            box.gpuiText = nil
            let reusedBefore = GPUIText.reusedLines
            let actual = try renderText(box, color: color, scale: scale, inset: inset, reusing: previous)
            XCTAssertEqual(GPUIText.reusedLines, reusedBefore)
            box.gpuiText = nil
            let expected = try renderText(box, color: color, scale: scale, inset: inset)
            assertSameGlyphs(actual, expected)
        }

        var shifted = origins
        shifted[18].x = 0.75
        shifted[18].y += 0.375
        let shiftedBox = TextBox(key: key, width: 290, lines: lines, origins: shifted, size: size)
        let reusedBefore = GPUIText.reusedLines
        shiftedBox.canReuseWrappedLines = true
        let actual = try renderText(shiftedBox, reusing: previous)
        XCTAssertEqual(GPUIText.reusedLines - reusedBefore, 18)
        shiftedBox.gpuiText = nil
        assertSameGlyphs(actual, try renderText(shiftedBox))

        for (index, offset) in [(0, CGFloat(0x1p-40)), (18, 1.0 / 256)] {
            var fractional = origins
            fractional[index].y += offset
            let sample = TextBox(key: key, width: 290, lines: lines, origins: fractional, size: size)
            sample.canReuseWrappedLines = true
            let original = try renderText(sample)
            sample.gpuiText = nil
            let repeated = try renderText(sample, reusing: original)
            let before = GPUIText.reusedLines
            let taller = try renderText(sample, inset: Insets(bottom: 19), reusing: repeated)
            XCTAssertEqual(GPUIText.reusedLines, before)
            sample.gpuiText = nil
            assertSameGlyphs(taller, try renderText(sample, inset: Insets(bottom: 19)))
        }
    }
}
#endif
