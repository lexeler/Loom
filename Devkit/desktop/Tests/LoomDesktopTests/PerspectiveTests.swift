@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import LoomGeometry
import XCTest

extension Affine {
    func tangent(at x: Double, _ y: Double) -> Affine {
        let p = apply(x, y), k = depth.at(x, y), u = Double(depth.u), v = Double(depth.v)
        var flat = Affine(a: (a - p.x * u) / k, b: (b - p.y * u) / k, c: (c - p.x * v) / k, d: (d - p.y * v) / k)
        let q = flat.apply(x, y)
        (flat.tx, flat.ty) = (p.x - q.x, p.y - q.y)
        return flat
    }
}

final class PerspectiveTests: XCTestCase {
    private let size = CGSize(width: 320, height: 240)

    private func open(_ body: String, _ state: String = "") throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile("\(state)\nZStack { \(body) }.frame(width: 320, height: 240)"), title: "", size: size, state: [:])
        screen.clock.uptime = { 0 }
        return screen
    }

    private func drawn(_ screen: Screen, at time: Double = 0) -> [String: Affine] {
        var log: [String: Affine] = [:]
        screen.draw { name, canvas, _ in
            log[name] = canvas.place
            return true
        }
        screen.frame(size, scale: 1, time: time)
        return log
    }

    private func projected(_ m: LoomTransform3D, _ x: Double, _ y: Double) -> CGPoint {
        let k = x * Double(m.m14) + y * Double(m.m24) + Double(m.m44)
        let across: Double = x * Double(m.m11) + y * Double(m.m21) + Double(m.m41)
        let down: Double = x * Double(m.m12) + y * Double(m.m22) + Double(m.m42)
        return CGPoint(x: across / k, y: down / k)
    }

    private func check(_ place: Affine?, _ width: Double, _ height: Double, _ message: String, line: UInt = #line, _ expected: (Double, Double) -> CGPoint) throws {
        let place = try XCTUnwrap(place, message, line: line)
        for (x, y) in [(0.0, 0.0), (width, 0), (width, height), (0, height), (width / 3, height / 5)] {
            let shown = place.apply(CGPoint(x: x, y: y)), right = expected(x, y)
            XCTAssertEqual(shown.x, right.x, accuracy: 1e-3, message, line: line)
            XCTAssertEqual(shown.y, right.y, accuracy: 1e-3, message, line: line)
        }
    }

    func testARotationIsSeenAsATrapezoid() throws {
        for (angle, axis, perspective) in [(50.0, "y", 500.0), (-70, "y", 300), (40, "x", 250), (130, "x", 500)] {
            let screen = try open("Media(\"face\").frame(width: 200, height: 130).rotation3D(\(angle), axis: \"\(axis)\", perspective: \(perspective))")
            let place = drawn(screen)["face"], turn = angle * .pi / 180
            try check(place, 200, 130, "\(angle) \(axis)") { x, y in
                let along = axis == "y" ? x - 100 : y - 65, across = axis == "y" ? y - 65 : x - 100
                let depth = axis == "y" ? -along * sin(turn) : along * sin(turn), k = 1 - depth / perspective
                let (moved, still) = (along * cos(turn) / k, across / k)
                return axis == "y" ? CGPoint(x: 160 + moved, y: 120 + still) : CGPoint(x: 160 + still, y: 120 + moved)
            }
        }
    }

    func testTheFacesOfACubeMeetAtOneEdge() throws {
        func face(_ name: String) -> String { "Media(\"\(name)\").frame(width: 240, height: 160)" }
        let ways: [(String, Double, Double)] = [("right", 0, 240), ("left", 240, 0)]
        for (way, near, far) in ways {
            let screen = try open("ZStack { \(face("one")) \(face("two")) }.frame(width: 240, height: 160).cube([\"progress\": 0.35, \"direction\": \"\(way)\"])")
            let faces = drawn(screen), one = try XCTUnwrap(faces["one"]), two = try XCTUnwrap(faces["two"])
            for y in [0.0, 80, 160] {
                let a = one.apply(near, y), b = two.apply(far, y)
                XCTAssertEqual(a.x, b.x, accuracy: 1e-3)
                XCTAssertEqual(a.y, b.y, accuracy: 1e-3)
            }
            let shared = one.apply(near, 160).y - one.apply(near, 0).y, other = one.apply(far, 160).y - one.apply(far, 0).y
            XCTAssertGreaterThan(abs(shared - other), 1)
        }
    }

    func testAFlippingCardAndATiltedViewAreTrapezoids() throws {
        let flip = try XCTUnwrap(LoomChildSwap("flip", animation: 0, rightToLeft: false, interruptsFlip: false, at: 0))
        let card = try XCTUnwrap(flip.card(at: 0.05)), turn = Turn(card).pose(CGRect(x: 0, y: 0, width: 200, height: 100))
        try check(turn, 200, 100, "flip") { x, y in
            let angle = card.degrees * .pi / 180, k = 1 + (x - 100) * sin(angle) / LoomChildSwap.perspective
            return CGPoint(x: 100 + card.scale * (x - 100) * cos(angle) / k, y: 50 + card.scale * (y - 50) / k)
        }
        XCTAssertGreaterThan(abs(turn.apply(0, 100).y - turn.apply(0, 0).y - turn.apply(200, 100).y + turn.apply(200, 0).y), 2)
        let screen = try open("Media(\"face\").frame(width: 200, height: 130).pointerTransform(pitch: 20, yaw: 30, perspective: 300, raw: true)")
        _ = drawn(screen)
        screen.move(CGPoint(x: 230, y: 160), held: false)
        for i in 1...120 { _ = drawn(screen, at: Double(i) / 60) }
        let tilted = try XCTUnwrap(drawn(screen, at: 3)["face"])
        XCTAssertFalse(tilted.isPlain)
        XCTAssertGreaterThan(abs(tilted.apply(0, 130).y - tilted.apply(0, 0).y - tilted.apply(200, 130).y + tilted.apply(200, 0).y), 5)
    }

    func testANestedTurnIsSeenThroughBothPlanes() throws {
        let inner = LoomTransform3D(rotationAngle: .pi / 4, x: 1, y: 0, z: 0).concatenating(lens(300))
        let outer = LoomTransform3D(rotationAngle: -.pi / 5, x: 0, y: 1, z: 0).concatenating(lens(400))
        let screen = try open("ZStack { Media(\"face\").frame(width: 200, height: 130).rotation3D(45, axis: \"x\", perspective: 300) }.frame(width: 240, height: 180).rotation3D(-36, perspective: 400)")
        try check(drawn(screen)["face"], 200, 130, "nested") { x, y in
            let first = projected(inner, x - 100, y - 65), second = projected(outer, Double(first.x), Double(first.y))
            return CGPoint(x: second.x + 160, y: second.y + 120)
        }
    }

    private func lens(_ distance: Double) -> LoomTransform3D {
        var lens = LoomTransform3D.identity
        lens.m34 = CGFloat(-1 / distance)
        return lens
    }

    func testClicksAndTheReadersFrameFollowTheTrapezoid() throws {
        let modifiers = ".rotation3D(60, perspective: 200)"
        let screen = try open("ZStack { Media(\"face\").frame(width: 200, height: 130) }.frame(width: 200, height: 130)\(modifiers).onTap { emit(\"tap\") }.accessibilityLabel(\"Face\")")
        let place = try XCTUnwrap(drawn(screen)["face"])
        var area = Area.nowhere
        for (x, y) in [(0.0, 0.0), (200, 0), (200, 130), (0, 130)] {
            let corner = place.apply(x, y)
            area = area.joined(Area(left: corner.x, top: corner.y, right: corner.x, bottom: corner.y))
            let inside = place.apply(x == 0 ? 2 : 198, y == 0 ? 2 : 128), outside = place.apply(x, y == 0 ? -2 : 132)
            let local = try XCTUnwrap(screen.hit(CGPoint(x: inside.x, y: inside.y), Screen.interactive)).local
            XCTAssertEqual(local.x, x == 0 ? 2 : 198, accuracy: 1e-3)
            XCTAssertEqual(local.y, y == 0 ? 2 : 128, accuracy: 1e-3)
            XCTAssertNil(screen.hit(CGPoint(x: outside.x, y: outside.y), Screen.interactive))
        }
        let frame = try XCTUnwrap(screen.accessNodes().first { $0.label == "Face" }).frame
        XCTAssertEqual(frame.minX, area.rect.minX, accuracy: 1e-3)
        XCTAssertEqual(frame.minY, area.rect.minY, accuracy: 1e-3)
        XCTAssertEqual(frame.width, area.rect.width, accuracy: 1e-3)
        XCTAssertEqual(frame.height, area.rect.height, accuracy: 1e-3)
    }

    func testAViewOnEdgeOrBehindTheEyeIsNeitherDrawnNorClicked() throws {
        let turns = [".rotation3D(90, perspective: 300)", ".rotation3D(-90, axis: \"x\")", ".transform(matrix: [1, 0, 0, 0.001, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, -1])"]
        for turn in turns {
            let screen = try open("Media(\"face\").frame(width: 200, height: 130)\(turn).onTap { emit(\"tap\") }")
            XCTAssertNil(drawn(screen)["face"], turn)
            for x in stride(from: 5.0, to: 320, by: 9) {
                for y in stride(from: 5.0, to: 240, by: 9) { XCTAssertNil(screen.hit(CGPoint(x: x, y: y), Screen.interactive), turn) }
            }
        }
    }

    func testAViewThatReachesPastTheEyeTakesClicksOnlyInFrontOfIt() throws {
        let screen = try open("Media(\"face\").frame(width: 300, height: 100).transform(matrix: [1, 0, 0, 0.01, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]).onTap { emit(\"tap\") }")
        let place = try XCTUnwrap(drawn(screen)["face"])
        for x in stride(from: 1.3, to: 320, by: 7) {
            for y in stride(from: 1.6, to: 240, by: 7) {
                let u = x - 160, v = y - 120, k = 1 - 0.01 * u
                let inside = k > 0 && abs(u / k) < 150 && abs(v / k) < 50
                XCTAssertEqual(screen.hit(CGPoint(x: x, y: y), Screen.interactive) != nil, inside, "\(x) \(y)")
            }
        }
        XCTAssertEqual(place.apply(150, 50).x, 160, accuracy: 1e-6)
        XCTAssertEqual(place.area(CGRect(x: 0, y: 0, width: 300, height: 100)).left, 160 - 1024 * 100 + 100, accuracy: 1)
    }

    func testTheUprightFitKeepsTheMiddleAndTheMeanSlopesOfTheCorners() {
        let lean = Affine(a: 0.8, b: 0.1, c: -0.2, d: 1.1, tx: 30, ty: 20, depth: Depth(u: 0.004, v: -0.002, w: 1))
        XCTAssertEqual(lean.determinant, 0.778, accuracy: 1e-6)
        let corners = [(10.0, 5.0), (110, 5), (110, 65), (10, 65)].map { lean.apply($0.0, $0.1) }
        let fit = lean.upright(over: CGRect(x: 10, y: 5, width: 100, height: 60))
        XCTAssertTrue(fit.isPlain)
        let middle = fit.apply(60, 35)
        XCTAssertEqual(middle.x, corners.map { $0.x }.reduce(0, +) / 4, accuracy: 1e-9)
        XCTAssertEqual(middle.y, corners.map { $0.y }.reduce(0, +) / 4, accuracy: 1e-9)
        XCTAssertEqual(fit.a, (corners[1].x - corners[0].x + corners[2].x - corners[3].x) / 200, accuracy: 1e-9)
        XCTAssertEqual(fit.b, (corners[1].y - corners[0].y + corners[2].y - corners[3].y) / 200, accuracy: 1e-9)
        XCTAssertEqual(fit.c, (corners[3].x - corners[0].x + corners[2].x - corners[1].x) / 120, accuracy: 1e-9)
        XCTAssertEqual(fit.d, (corners[3].y - corners[0].y + corners[2].y - corners[1].y) / 120, accuracy: 1e-9)
    }

    func testAnInverseLeadsBackAndAPlainMatrixStaysPlain() throws {
        let lean = Affine(a: 0.8, b: 0.1, c: -0.2, d: 1.1, tx: 30, ty: 20, depth: Depth(u: 0.004, v: -0.002, w: 1))
        for (x, y) in [(0.0, 0.0), (100, 0), (100, 60), (37, 11)] {
            let shown = lean.apply(x, y), back = try XCTUnwrap(lean.inverse).apply(shown.x, shown.y), whole = lean.then(try XCTUnwrap(lean.inverse)).apply(x, y)
            for (a, b) in [(back.x, x), (back.y, y), (whole.x, x), (whole.y, y)] { XCTAssertEqual(a, b, accuracy: 1e-3) }
            let moved = lean.moved(5, 7).apply(x, y), same = lean.apply(x + 5, y + 7)
            XCTAssertEqual(moved.x, same.x, accuracy: 1e-3)
            XCTAssertEqual(moved.y, same.y, accuracy: 1e-3)
        }
        XCTAssertFalse(lean.isStraight || lean.isEven || lean.isUniform || lean.zoom != nil || lean.isMirrored)
        XCTAssertTrue(Affine.scale(-1, 1).then(lean).isMirrored)
        for angle in [0.0, 180, 360] {
            let spin = try XCTUnwrap(LoomRotation3D(.record(["value": .double(angle == 0 ? 720 : angle)]))).transform
            XCTAssertNil(Affine(leaning: spin, over: CGSize(width: 2000, height: 2000)))
        }
        XCTAssertLessThanOrEqual(MemoryLayout<Affine>.size, 64)
    }

    func testThePictureOfATurnedViewHasTheSizeOfItsNearestPartAndALimit() {
        func raster(_ t: Affine, _ width: Double, _ height: Double, scale: Double = 1) -> Double {
            t.raster(over: Area(left: 0, top: 0, right: width, bottom: height), scale: scale) ?? 0
        }
        let door = Affine(depth: Depth(u: 0.005, v: 0, w: 1))
        XCTAssertEqual(raster(door, 100, 100), 1.125)
        XCTAssertEqual(raster(Affine(depth: Depth(u: -0.005, v: 0, w: 1)), 100, 100), 4.5)
        for u in stride(from: Float(-0.02), through: 0.02, by: 0.0007) where u != 0 {
            for side in [40.0, 300, 3000, 90_000] {
                for scale in [1.0, 2, 3] {
                    let size = raster(Affine(depth: Depth(u: u, v: u / 3, w: 1)), side, side / 2, scale: scale) * scale
                    XCTAssertGreaterThan(size, 0)
                    XCTAssertLessThanOrEqual(side * size, 4096.001)
                    XCTAssertLessThanOrEqual(side * side / 2 * size * size, 4_194_305)
                }
            }
        }
    }

    func testAFlipDrawsItsPictureInFewSizes() throws {
        let flip = try XCTUnwrap(LoomChildSwap("flip", animation: 0, rightToLeft: false, interruptsFlip: false, at: 0)), bounds = CGRect(x: 0, y: 0, width: 300, height: 200)
        var sizes: Set<Double> = [], frames = 0, pixels = 0.0
        for step in 0..<120 {
            guard flip.isRunning(at: Double(step) / 120), let card = flip.card(at: Double(step) / 120) else { continue }
            var canvas = Canvas()
            canvas.t = Turn(card).pose(bounds)
            _ = canvas.turned(Area(left: -500, top: -500, right: 800, bottom: 700), over: bounds) { inner, _ in
                if sizes.insert(inner.t.a).inserted { pixels += 60_000 * inner.t.a * inner.t.a }
            }
            frames += 1
        }
        XCTAssertLessThan(pixels, 60_000 * 5)
        XCTAssertGreaterThan(frames, 20)
        XCTAssertLessThanOrEqual(sizes.count, 6)
        XCTAssertLessThanOrEqual(sizes.max() ?? 9, 1.5)
    }
}
