@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomGeometry
import XCTest

final class TurnedTests: XCTestCase {
    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile("ZStack { \(body) }.fillWidth().fillHeight()"), title: "", size: CGSize(width: 160, height: 120), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["turned.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testTextTurnsAndMirrors() throws {
        for view in ["Text(\"Turned\").font(24)", "Text(\"Hi 👋\").font(24)", "HStack { Text(\"A\") Rect().fill(\"red\").frame(width: 30, height: 20) }", "Text(\"Turned\").mask(\"gradient\")"] {
            let straight = try shot(view), shots = try [".rotation(180)", ".rotation(90)", ".rotation(20)", ".scale(x: -1, y: 1)", ".scale(x: 1, y: -1)", ".transform(matrix: [1, 0.3, -0.4, 1, 0, 0])", ".transform(matrix: [1.5, 0, 0, 0.8, 0, 0])"].map { try shot(view + $0) }
            XCTAssertEqual(Set(shots + [straight]).count, 8, view)
            XCTAssertEqual(straight, try shot(view + ".rotation(0)"), view)
        }
    }

    func testAnUnevenScaleStretchesTheWholeView() throws {
        let views = [
            "Rect().fill(\"red\").cornerRadius(16).frame(width: 50, height: 32)",
            "Circle().fill(\"red\").frame(width: 40, height: 40)",
            "Rect().fill(\"red\").border(\"blue\", 6).cornerRadius(12).frame(width: 50, height: 32)",
            "Rect().border(\"blue\", width: 3, dash: [6, 4]).cornerRadius(12).frame(width: 50, height: 32)",
            "Rect().gradient(type: \"conic\", colors: [\"red\", \"blue\"]).cornerRadius(12).frame(width: 50, height: 32)",
            "Text(\"Wide\").font(20)",
            "Text(\"Hi 👋\").font(20)",
            "Text(\"Wide\").font(20).padding(6).background(\"yellow\").cornerRadius(14)",
            "ZStack { Rect().fill(\"red\") Circle().fill(\"blue\") }.frame(width: 50, height: 32).cornerRadius(16).clip()",
            "ZStack { Text(\"Wide\").font(30) }.frame(width: 50, height: 32).background(\"yellow\").cornerRadius(16).clip()",
            "Rect().fill(\"red\").frame(width: 50, height: 32).mask(path: \"M0 32 L25 0 L50 32\", stroke: 6)",
        ]
        for view in views {
            for (across, down) in [(2.0, 1.0), (0.5, 1.5)] {
                let stretched = try shot(view + ".transform(matrix: [\(across), 0, 0, \(down), 0, 0])")
                XCTAssertNotEqual(stretched, try shot(view), view)
                XCTAssertEqual(try shot(view + ".scale(x: \(across), y: \(down))"), stretched, view)
                XCTAssertEqual(try shot("ZStack { \(view) }.scale(x: \(across), y: \(down))"), stretched, view)
                XCTAssertEqual(try shot(view + ".keyframes(scaleX: [\(across), \(across)], scaleY: [\(down), \(down)], duration: 9)"), stretched, view)
            }
            XCTAssertEqual(try shot(view + ".rotation3D(60, axis: \"x\", perspective: 0)"), try shot(view + ".transform(matrix: [1, 0, 0, 0.5, 0, 0])"), view)
        }
    }

    func testCornersAndLettersAreStretchedWithTheirView() throws {
        func halfTurned(_ view: String) -> String { "ZStack { \(view).scale(x: -2, y: -1) }.frame(width: 120, height: 60).rotation(180)" }
        for view in ["Circle().fill(\"red\").frame(width: 40, height: 40)", "Rect().fill(\"red\").border(\"blue\", 6).cornerRadius(12).frame(width: 50, height: 32)", "Text(\"Wide\").font(20).frame(width: 60, height: 40)"] {
            let (stretched, turned) = (try pixels(of: shot(view + ".scale(x: 2, y: 1)"), count: 320 * 240), try pixels(of: shot(halfTurned(view)), count: 320 * 240))
            XCTAssertTrue(stretched.contains { $0 < 100 })
            XCTAssertLessThanOrEqual(zip(stretched, turned).map { abs(Int($0) - Int($1)) }.max() ?? 255, 32, view)
        }
    }

    func testAChildOfAViewThatCannotBeStretchedIsStretchedOnItsOwn() throws {
        try XCTSkipUnless(loom_glass_supported())
        let circle = "Circle().fill(\"red\").frame(width: 40, height: 40)", clear = "Rect().fill(\"white\").frame(width: 10, height: 10).blend(\"multiply\")", scale = ".scale(x: 2, y: 1)"
        XCTAssertEqual(try shot("ZStack { \(circle) \(clear) }\(scale)"), try shot("ZStack { \(circle).transform(matrix: [2, 0, 0, 1, 0, 0]) \(clear)\(scale) }"))
    }

    func testAStretchedViewKeepsTheBlendsAndBackdropsInIt() throws {
        guard loom_glass_supported() else { return }
        let sheet = "Rect().fill(\"yellow\").cornerRadius(12).frame(width: 60, height: 60)", dot = "Circle().fill(\"blue\").frame(width: 30, height: 30)"
        let multiply = ".blend(\"multiply\")", scale = ".scale(x: 2, y: 1)"
        XCTAssertEqual(try shot("ZStack { \(sheet) \(dot)\(multiply) }\(scale)"), try shot("ZStack { \(sheet)\(scale) \(dot)\(multiply)\(scale) }"))
        let mixed = try shot("ZStack { \(sheet)\(scale) ZStack { \(dot)\(scale) }\(multiply) }")
        XCTAssertNotEqual(mixed, try shot("ZStack { \(sheet)\(scale) ZStack { \(dot)\(scale) } }"))
        XCTAssertEqual(try shot("ZStack { \(sheet)\(scale) ZStack { \(dot) }\(multiply)\(scale) }"), mixed)
        XCTAssertEqual(try shot("ZStack { \(sheet) ZStack { \(dot) }\(multiply) }\(scale)"), mixed)
        func panel(_ modifier: String) -> String {
            "ZStack { Rect().fill(\"red\").frame(width: 140, height: 80) Rect().fill(\"blue\").frame(width: 40, height: 80) ZStack { Rect().backdrop(\"popover\").cornerRadius(10).frame(width: 50, height: 40) }\(modifier) }"
        }
        let live = try shot(panel(scale)), flat = try shot(panel(".scale(x: -2, y: 1)"))
        XCTAssertEqual(try shot(panel(".transform(matrix: [2, 0, 0, 1, 0, 0])")), live)
        XCTAssertGreaterThan(try zip(pixels(of: live, count: 320 * 240), pixels(of: flat, count: 320 * 240)).map { abs(Int($0) - Int($1)) }.max() ?? 0, 100)
    }

    func testAGradientTurnsWithItsView() throws {
        let box = "Rect().gradient(colors: [\"#ff0000\", \"#ff0000\", \"#0000ff\", \"#0000ff\"], stops: [0, 0.5, 0.5, 1], angle: 0).frame(width: 80, height: 40)"
        func halves(_ stack: String, _ colors: [String], _ size: String) throws -> Data {
            try shot("\(stack)(spacing: 0) { \(colors.map { "Rect().fill(\"\($0)\").frame(\(size))" }.joined(separator: " ")) }")
        }
        let reversed = try halves("HStack", ["#0000ff", "#ff0000"], "width: 40, height: 40")
        for half in [".rotation(180)", ".scale(x: -1, y: 1)", ".transform(matrix: [-1, 0, 0, -1, 0, 0])"] { XCTAssertEqual(try shot(box + half), reversed, half) }
        XCTAssertEqual(try shot(box + ".rotation(90)"), try halves("VStack", ["#ff0000", "#0000ff"], "width: 40, height: 40"))
    }

    func testAShadowTurnsWithItsView() throws {
        let plate = "Rect().fill(\"red\").frame(width: 80, height: 20).shadow(radius: 6, y: 8)"
        XCTAssertNotEqual(try shot(plate + ".rotation(180)"), try shot(plate))
        XCTAssertNotEqual(try shot("ZStack { \(plate) }.rotation(30)"), try shot("Rect().fill(\"red\").frame(width: 80, height: 20).rotation(30)"))
    }

    func testATextWithAnEmojiIsBlurredRecoloredAndCastsItsOwnShadow() throws {
        let text = "Text(\"Hi 👋\").font(24).color(\"white\")"
        let shots = try [".blur(3)", ".colorEffect(\"tint\", \"#0000FF\")", ".shadow(color: \"black\", radius: 3, opacity: 0.8, path: false)", ""].map { try shot(text + $0) }
        XCTAssertEqual(Set(shots).count, 4)
    }

    private static var draw: () -> Void = {}

    private static func paint() {
        Canvas().fill(CGRect(x: 0, y: 0, width: 100, height: 100), Ink(1, 1, 1))
        draw()
    }

    private func capture(_ drawing: @escaping () -> Void) throws -> Data {
        Self.draw = drawing
        defer { Self.draw = {} }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(loom_host_capture(file.path, 100, 100, 1, { _, _, _, _ in TurnedTests.paint() },
                                       { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        return try Data(contentsOf: file)
    }

    func testAShadowDrawnWithoutABitmapTurnsWithItsShape() throws {
        let box = CGRect(x: 0, y: 0, width: 30, height: 20), black = Ink(0, 0, 0)
        for turn in [Affine.scale(-1, 1).then(.translation(60, 30)), Affine.rotation(.pi / 4).then(.translation(50, 20)), Affine.rotation(.pi).then(.translation(70, 70))] {
            var c = Canvas()
            c.t = turn
            let hard = try capture { c.shadow(box, Radii(4), dx: 12, dy: 6, blur: 0, black) }
            XCTAssertEqual(hard, try capture { c.moved(12, 6, opacity: 1).fill(box, Radii(4), black) })
            let soft = try capture { c.shadow(box, Radii(4), dx: 12, dy: 6, blur: 3, black) }
            XCTAssertNotEqual(soft, hard)
            XCTAssertNotEqual(soft, try capture {})
        }
    }

    private func pixels(_ drawing: @escaping () -> Void) throws -> [UInt8] { try pixels(of: capture(drawing), count: 100 * 100) }

    private func pixels(of picture: Data, count: Int) throws -> [UInt8] {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try picture.write(to: file)
        let id = loom_image_open(file.path)
        defer { loom_image_close(id) }
        var bytes = [UInt8](repeating: 0, count: count * 4), read = false
        _ = try capture { if !read { read = loom_image_copy(id, &bytes, bytes.count) } }
        XCTAssertTrue(read)
        return bytes
    }

    func testATurnedShadowIsAsSoftAsAnUprightOne() throws {
        let box = CGRect(x: 0, y: 0, width: 30, height: 20)
        func shadow(_ turn: Affine, dx: Double, dy: Double) throws -> [UInt8] {
            var c = Canvas()
            c.t = turn
            return try pixels { c.shadow(box, Radii(4), dx: dx, dy: dy, blur: 3, Ink(0, 0, 0)) }
        }
        let pairs = [(try shadow(Affine.rotation(.pi).then(.translation(70, 70)), dx: 12, dy: 6), try shadow(.translation(40, 50), dx: -12, dy: -6)),
                     (try shadow(Affine.scale(-2, 2).then(.translation(80, 10)), dx: 0, dy: 6), try shadow(Affine.scale(2, 2).then(.translation(20, 10)), dx: 0, dy: 6))]
        for (turned, upright) in pairs {
            XCTAssertTrue(upright.contains { $0 > 20 && $0 < 235 })
            XCTAssertLessThanOrEqual(zip(turned, upright).map { abs(Int($0) - Int($1)) }.max() ?? 255, 32)
        }
    }

    func testARoundedClipTurnsWithItsChildren() throws {
        let clipped = "ZStack { Rect().fill(\"red\").frame(width: 80, height: 80) }.cornerRadius(20).clip().rotation(45)"
        let square = "ZStack { Rect().fill(\"red\").frame(width: 80, height: 80) }.clip().rotation(45)"
        XCTAssertNotEqual(try shot(clipped), try shot(square))
        func framed(_ modifier: String) -> String { "ZStack { Text(\"MMMMMM\").font(60).background(\"red\").rotation(180) }.frame(width: 80, height: 60)\(modifier).clip()" }
        XCTAssertNotEqual(try shot(framed(".cornerRadius(24)")), try shot(framed("")))
    }

    func testAViewThatCannotBeTurnedAsAWholeTurnsItsChildren() throws {
        let label = "Text(\"Turned\").font(24)", mixed = "Rect().fill(\"red\").frame(width: 20, height: 20).blend(\"multiply\").opacity(0.01)"
        XCTAssertNotEqual(try shot("VStack { \(label) \(mixed) }.rotation(180)"), try shot("VStack { \(mixed) \(label) }"))
    }

    func testASqueezedViewKeepsItsDetailInFewSizes() {
        func size(_ t: Affine) -> Double {
            var canvas = Canvas(), size = 0.0
            canvas.t = t
            _ = canvas.turned(Area(left: 0, top: 0, right: 100, bottom: 100)) { inner, _ in size = inner.t.a }
            return size
        }
        for (across, down, expected) in [(1.0, 0.3, 1.0), (1.02, 0.2, 1), (0.1, 0.5, 0.5), (0.3, 0.7, 11 / 16), (4, 1, 2), (1e-3, 2e-3, 1 / 16)] {
            XCTAssertEqual(size(.scale(across, down)), expected)
            XCTAssertEqual(size(Affine.scale(across, down).then(.rotation(1))), expected)
        }
        XCTAssertEqual(size(Affine.scale(0.3, 0.3).then(.rotation(1))), 0.3, accuracy: 1 / 4096)
    }

    func testAPlaceIsKeptInTheWindowThroughTurns() {
        var canvas = Canvas()
        canvas.t = Affine.rotation(.pi / 2).then(.translation(50, 10))
        let window = canvas.t.apply(7, 3)
        var seen: [(x: Double, y: Double)] = []
        _ = canvas.turned(Area(left: 0, top: 0, right: 100, bottom: 100)) { inner, visible in
            XCTAssertTrue(inner.t.isStraight)
            XCTAssertEqual(visible.left, -10, accuracy: 1e-6)
            XCTAssertEqual(visible.top, -50, accuracy: 1e-6)
            seen.append(inner.place.apply(7, 3))
            var nested = inner
            nested.t = Affine.scale(-1, 1).then(inner.t)
            _ = nested.turned(visible) { deepest, _ in seen.append(deepest.place.apply(-7, 3)) }
            seen.append(inner.unturned.t.apply(7, 3))
        }
        XCTAssertNil(canvas.unturned.frame)
        for point in seen {
            XCTAssertEqual(point.x, window.x, accuracy: 1e-6)
            XCTAssertEqual(point.y, window.y, accuracy: 1e-6)
        }
        XCTAssertEqual(seen.count, 3)
        XCTAssertFalse(Canvas().turned(Area(left: 0, top: 0, right: 1, bottom: 1)) { _, _ in XCTFail() })
    }

    private func leaned(_ body: String) throws -> [UInt8] {
        let document = try LoomCompiler.compile("ZStack { Rect().fill(\"#ffffff\").fillWidth().fillHeight() \(body) }.fillWidth().fillHeight()")
        let screen = try Screen(document: document, title: "", size: CGSize(width: 320, height: 240), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["lean.loom", "--size", "320x240", "--scale", "2", "--shot", file.path])))
        return try pixels(of: Data(contentsOf: file), count: 640 * 480)
    }

    func testThePixelsOfARotationAreTheTrapezoidOfTheFormula() throws {
        let card = "ZStack { Rect().fill(\"#ff0000\").frame(width: 200, height: 130) Rect().fill(\"#0000ff\").frame(width: 100, height: 130).offset(x: 50) }.frame(width: 200, height: 130)"
        let round = card + ".cornerRadius(40).clip()"
        var lens = LoomTransform3D.identity
        lens.m34 = -1 / 300
        let turn = LoomTransform3D(rotationAngle: 0.9, x: 0, y: 1, z: 0).concatenating(lens)
        for (view, radius, opacity) in [(card, 0.0, 1.0), (round, 40, 1), (round + ".opacity(0.5)", 40, 0.5)] {
            let seen = try leaned("\(view).rotation3D(\(0.9 * 180 / Double.pi), perspective: 300)")
            let leaning = try XCTUnwrap(Affine(leaning: turn, over: CGSize(width: 200, height: 130)))
            let place = Affine.translation(-100, -65).then(leaning).then(.translation(160, 120)), back = try XCTUnwrap(place.inverse)
            var counts = [0, 0, 0]
            for y in stride(from: 1, to: 480, by: 3) {
                for x in stride(from: 1, to: 640, by: 3) {
                    let p = back.apply((Double(x) + 0.5) / 2, (Double(y) + 0.5) / 2)
                    let u: Double = abs(p.x - 100), v: Double = abs(p.y - 65)
                    let reachAcross: Double = max(0, u - 100 + radius), reachDown: Double = max(0, v - 65 + radius)
                    let corner: Double = hypot(reachAcross, reachDown) - radius
                    let edge = radius > 0 && u > 100 - radius && v > 65 - radius ? corner : max(u - 100, v - 65)
                    guard abs(edge) > 4, abs(p.x - 100) > 4 else { continue }
                    let kind = edge > 0 ? 0 : p.x < 100 ? 1 : 2, faded = UInt8((255 * (1 - opacity)).rounded())
                    let right: [UInt8] = [[255, 255, 255], [faded, faded, 255], [255, faded, faded]][kind]
                    let at = (y * 640 + x) * 4
                    counts[kind] += 1
                    for i in 0..<3 where abs(Int(seen[at + i]) - Int(right[i])) > 3 { return XCTFail("\(view) \(x) \(y): \(seen[at..<at + 3]) is not \(right)") }
                }
            }
            XCTAssertGreaterThan(counts.min() ?? 0, 500)
        }
    }

    func testALargeCornerIsSeenInPerspective() throws {
        let seen = try leaned("Rect().fill(\"#ff0000\").frame(width: 200, height: 130).cornerRadius(topLeading: 110, curve: \"path\").rotation3D(-50, perspective: 300)")
        var lens = LoomTransform3D.identity
        lens.m34 = -1 / 300
        let turn = LoomTransform3D(rotationAngle: -50 * .pi / 180, x: 0, y: 1, z: 0).concatenating(lens)
        let leaning = try XCTUnwrap(Affine(leaning: turn, over: CGSize(width: 200, height: 130)))
        let back = try XCTUnwrap(Affine.translation(-100, -65).then(leaning).then(.translation(160, 120)).inverse)
        var counts = [0, 0, 0]
        for y in stride(from: 1, to: 480, by: 3) {
            for x in stride(from: 1, to: 640, by: 3) {
                let p = back.apply((Double(x) + 0.5) / 2, (Double(y) + 0.5) / 2)
                let away: Double = hypot(p.x - 110, p.y - 110) - 110
                let side = max(abs(p.x - 100) - 100, abs(p.y - 65) - 65), inCorner = p.x < 110 && p.y < 110
                let edge = inCorner ? max(side, away) : side
                guard abs(edge) > 4 else { continue }
                let kind = edge < 0 ? 0 : side < 0 ? 1 : 2, at = (y * 640 + x) * 4
                counts[kind] += 1
                let right: [UInt8] = kind == 0 ? [0, 0, 255] : [255, 255, 255]
                for i in 0..<3 where abs(Int(seen[at + i]) - Int(right[i])) > 3 { return XCTFail("\(x) \(y): \(seen[at..<at + 3])") }
            }
        }
        XCTAssertGreaterThan(counts.min() ?? 0, 100)
    }
}
